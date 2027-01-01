import assert from 'node:assert/strict';
import {mkdir, mkdtemp, readFile, readdir, rm, utimes, writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {Vault,defaultConfig,ingest,readInputs,refreshWork} from '../vendor/context-hub/packages/core/dist/index.js';
import {rebuildDashboard} from '../vendor/context-hub/packages/core/dist/dashboard.js';

// 端末の依頼を一時Vaultで2度受け付け、生成した一式を端末の検査に戻す。
const root=await mkdtemp(join(tmpdir(),'ctx-work-'));
try {
  const config=defaultConfig(join(root,'vault'),join(root,'state'));
  const vault=new Vault(config);
  await vault.init();
  await mkdir(join(config.vaultPath,"Input"),{recursive:true});
  await rebuildDashboard(config);
  await refreshWork(config);
  const packet=JSON.parse(await readFile(process.argv[2],'utf8'));
  for(const [id,raw] of Object.entries(packet)) {
    assert.match(id,/^REQ-[a-z0-9]{32}$/);
    const path=join(config.vaultPath,'Input',id+'.md');
    await writeFile(path,raw,{flag:'wx'});
    await utimes(path,new Date(0),new Date(0));
  }
  assert.equal((await ingest(config)).accepted,Object.keys(packet).length);
  assert.equal((await ingest(config)).deduped,Object.keys(packet).length);
  assert.equal((await readInputs(config)).length,0);
  const files={};
  for(const path of await readdir(config.vaultPath,{recursive:true})){
    if (/\.(md|json)$/.test(path)) files[path]=await readFile(join(config.vaultPath,path),'utf8');
  }
  process.stdout.write(JSON.stringify(files));
} finally {
  await rm(root,{recursive:true,force:true});
}
