import assert from 'node:assert/strict';
import {mkdtemp, readdir, rm, utimes} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {createInterface} from 'node:readline';
import {
  Vault, MockLlm, organize, setClientPreferences, addProject, capture, defaultConfig, ingest, itemKey, migrateWork, previewMigration, readPublicWork,
  readWorkScreen, rebuildDashboard, setItemResolution, setItemSchedule, todayIn,
} from '../vendor/context-hub/packages/core/dist/index.js';

// 端末から受け取るのはテスト用の受付1件だけ。実行ごとに空の一時Vaultを作る。
const root = await mkdtemp(join(tmpdir(), 'ctx-cutover-'));
const config = defaultConfig(join(root, 'vault'), join(root, 'state'));
const vault = new Vault(config);
const project = 'gallery';
async function publish() {
  const files = {};
  for (const path of await readdir(config.vaultPath, {recursive:true})) {
    if (/\.(md|json)$/.test(path)) files[path] = await vault.read(path);
  }
  const screen = (await readWorkScreen(config)).screen;
  const shared = await readPublicWork(config);
  assert.deepEqual(shared.counts, screen.summary.counts);
  assert.equal(shared.generation, screen.generation);
  assert.deepEqual(shared.today, screen.summary.today);
  assert.equal(JSON.stringify(shared).includes('白い台紙'), false);
  process.stdout.write(JSON.stringify(files)+'\n');
}
try {
  await vault.init();
  await addProject(config, {id:project, title:'展示会'});
  const fields = {source:'cli', project, occurredAt:new Date().toISOString()};
  const action = async (text, question=false) => {
    const {inputId} = await capture(config, {...fields, kind:'action', text, ...(question && {meta:{action_section:'open'}})});
    return itemKey(project, question ? 'open':'next', inputId, text);
  };
  // 実績だけのメモは記録に残し、本人の問いと未確認の問いの候補を区別する。
  for (const [quote,role] of [['展示の案内を掲示した。','observation'], ['雨天時の会場はどこにするか迷う。','question_candidate']]) {
    await capture(config,{...fields,kind:'memo',text:quote});
    const reply = JSON.stringify({
      category:'unclassified', summary:quote, project_candidates:[], next_action_suggestions:[],
      extracted:{current:[],next:[],open:[]}, knowledge_candidate:null, new_project_hint:null,
      segments:[{part:0,quote,role}],
    });
    assert.equal((await organize(config,new MockLlm([reply]))).processed,1);
  }
  const task = await action('案内図を印刷する');
  await action('受付をどこにするか',true);
  const question = await action('台紙の色はどうするか',true);
  await setItemResolution(config, {source:'cli',projectId:project,itemKey:question,action:'resolve',decision:{decided:'白い台紙'}});
  await setItemSchedule(config,{source:'cli',projectId:project,itemKey:task,due:todayIn(config),reviewAfter:null});
  await setClientPreferences(config, {source:'cli', sourceEventId:'picks', payload:{
    schema_version:1, device:'sample', groups:{today_all:{
      updated_at:fields.occurredAt, value:{date:todayIn(config), picks:[{item_key:task, project_id:project, text:'案内図を印刷する'}]},
    }},
  }});
  await rebuildDashboard(config);
  const review = await previewMigration(config);
  assert.deepEqual(review.before, review.after);
  assert.deepEqual(review.past, {total:1, questions:1});
  assert.equal(review.today.length, 1);
  await migrateWork(config,'apply',review.plan);
  await migrateWork(config,'activate',review.plan,true);
  await publish();
  const input = createInterface({input:process.stdin});
  for await (const line of input) {
    const entries=Object.entries(JSON.parse(line));
    assert.equal(entries.length,1);
    const [[id, raw]]=entries;
    assert.match(id,/^REQ-[a-z0-9]{32}$/);
    const path='Input/'+id+'.md';
    assert.ok(await vault.create(path,raw));
    await utimes(join(config.vaultPath,path), new Date(0), new Date(0));
    assert.equal((await ingest(config)).accepted,1);
    assert.equal((await ingest(config)).deduped,1);
    await publish();
    await migrateWork(config,'pause',review.plan);
    await publish();
    await migrateWork(config,'resume',review.plan,true);
    await publish();
    break;
  }
} finally {
  process.stdin.destroy();
  await rm(root,{recursive:true,force:true});
}
