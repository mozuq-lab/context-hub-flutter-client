// 画面のはみ出しを探すテスト（test/layout_sweep_test.dart）の見本を、固定参照の本体から作る。記録はすべて架空のもの。
// 本体の更新の確かめ（scripts/upgrade/sample.mjs）が作る見本のVaultに、長い名前・長い項目・件数の多い一覧を足す。
// 見本は書いた日の日付のまま取り込むので、画面の並びを新しくしたいときだけ作り直す（形式の比較 check_fixture_drift.mjs の対象ではない）。
import {mkdtemp,readFile,readdir,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
import {MockLlm,Vault,addProject,capture,defaultConfig,runCycle} from '../vendor/context-hub/packages/core/dist/index.js';

async function filesAt(dir,prefix=''){
  const out={};
  for(const e of await readdir(dir,{withFileTypes:true})){
    if(e.name.startsWith('.'))continue;
    const p=prefix+e.name;
    if(e.isDirectory())Object.assign(out,await filesAt(join(dir,e.name),p+'/'));else out[p]=await readFile(join(dir,e.name),'utf8');
  }
  return out;
}
// アプリが読まない記録（lib/core/models.dartのsnapshotSkippedPaths）は取り込まない。
const models=await readFile('lib/core/models.dart','utf8');
const skipped=[...models.match(/const snapshotSkippedPaths = \[([\s\S]*?)\n\];/)[1].matchAll(/^  '([^']+)'/gm)].map(m=>m[1]);
const root=await mkdtemp(join(tmpdir(),'hub-layout-fixture-'));
try{
  const made=spawnSync(process.execPath,['vendor/context-hub/scripts/upgrade/sample.mjs','vendor/context-hub/packages/core/dist/index.js',root].map((a,i)=>i===1?join(process.cwd(),a):a),{encoding:'utf8'});
  if(made.status!==0)throw new Error(made.stderr);
  const config=defaultConfig(join(root,'vault'),join(root,'state')),occurredAt=new Date().toISOString();
  await new Vault(config).init();
  // 使う端末だけが有効にする画面（調べてまとめる）も、入力の欄まで開けるようにする。
  config.research={...config.research,enabled:true};
  // 折り返せる所の少ない、長い名前と長い項目。
  await addProject(config,{id:'long-names',title:'春の地域イベントで配る案内冊子と会場の掲示物をまとめて作り直すプロジェクト2027'});
  const add=(text,extra={})=>capture(config,{source:'cli',occurredAt,project:'long-names',text,kind:'action',...extra});
  await add('会場の担当の人に、搬入の時間と机の数と電源の場所を確かめて、決まったことを冊子の最後のページと掲示物の両方に書き足し、印刷所に渡す前にもう一度みんなで読み合わせる',{due:occurredAt.slice(0,10),effort:'half-day'});
  await add('https://example.com/a-very-long-address-without-any-place-to-break/2027/spring/booklet-and-posters.pdf を読む');
  await add('冊子の部数を、去年の残りと今年の申し込みの数を見くらべてから、300部と500部のどちらにするか',{meta:{action_section:'open'}});
  // 件数の多い一覧。
  for(let i=1;i<=40;i++)await add(`掲示物${i}枚目の下書きを直す`);
  for(let i=1;i<=30;i++)await capture(config,{source:'cli',occurredAt,project:'long-names',text:`打ち合わせの記録${i}。掲示物の色と大きさについて話した。`});
  const cycle=await runCycle(config,new MockLlm());
  if(cycle.organize.failed)throw new Error('見本の整理に失敗しました');
  const files=Object.fromEntries(Object.entries(await filesAt(config.vaultPath)).filter(([p])=>!skipped.some(s=>p===s||p.startsWith(s+'/'))&&/\.(md|json)$/.test(p)).sort(([a],[b])=>a<b?-1:1));
  await writeFile('test/fixtures/layout-vault.json',JSON.stringify(files,null,1)+'\n');
  console.log(`画面の見本のVaultを作りました（${Object.keys(files).length}ファイル）`);
}finally{await rm(root,{recursive:true,force:true});}
