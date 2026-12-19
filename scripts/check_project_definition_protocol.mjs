// Dartが保存したプロジェクトの名前・別名・キーワード（と望む結果・やらないこと）の変更REQを、固定参照の本体が受理して定義へ反映するかを検査する。
// 反映後の登録簿hashを出力し、アプリが同じ値を求めるかをテストで比べる。
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm,utimes,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,basename} from 'node:path';
import {parseIntake,defaultConfig,Vault,ingest,readProjects,readProjectDefinitionChanges,rebuildDashboard,hash,parseMarkdown,projectRegistryHash,notDoingLines} from '../vendor/context-hub/packages/core/dist/index.js';
const [file,fixture,out]=process.argv.slice(2),raw=await readFile(file,'utf8'),path=`Input/${basename(file)}`,packet=parseIntake(path,raw,8000);
assert.equal(packet.operation,'project-definition');assert.equal(packet.text,'');assert.equal(packet.confirmed,true);
const root=await mkdtemp(join(tmpdir(),'ctx-definition-protocol-'));
try{
 const config=defaultConfig(join(root,'vault'),join(root,'state')),vault=new Vault(config);await vault.init();
 const files=JSON.parse(await readFile(fixture,'utf8'));for(const[p,value]of Object.entries(files.files??files))await vault.write(p,value);
 const definitionPath=`10_projects/${packet.project_id}/project.md`,before=await vault.read(definitionPath);
 assert.equal(hash(before),packet.project_hash);
 await vault.create(path,raw);await utimes(await vault.path(path),new Date(0),new Date(0));
 assert.equal((await ingest(config)).accepted,1);const again=await ingest(config);assert.equal(again.accepted,0);assert.equal(again.rejected,0);assert.ok(again.deduped>=1);
 const ack=JSON.parse(await vault.read(`90_system/intake/${packet.request_id}.json`));
 assert.equal(ack.result.projectId,packet.project_id);assert.equal(ack.result.deduped,false);
 const project=(await readProjects(config)).find(p=>p.id===packet.project_id);
 assert.deepEqual({title:project.title,aliases:project.aliases,keywords:project.keywords},{title:packet.title,aliases:packet.aliases,keywords:packet.keywords});
 // 望む結果は、送ったときだけその文になり、送らなければ前の文を保つ。
 assert.equal(project.outcome,packet.outcome===undefined?parseMarkdown(before).meta.outcome??undefined:packet.outcome||undefined);
 // やらないことも、送ったときだけその行になり（空の一覧は外す）、送らなければ前の行を保つ。
 assert.deepEqual(project.not_doing??[],packet.not_doing===undefined?notDoingLines(parseMarkdown(before).meta.not_doing):notDoingLines(packet.not_doing));
 assert.equal((await readProjectDefinitionChanges(vault)).length,1);
 // 本文と状態は変えない。
 assert.equal(parseMarkdown(await vault.read(definitionPath)).text,parseMarkdown(before).text);
 assert.equal(project.status,parseMarkdown(before).meta.status);
 assert.equal(await vault.read(path),raw);
 await rebuildDashboard(config,{now:new Date('2026-11-02T00:00:00Z')});
 const snapshot={};for(const dir of ['00_inbox','10_projects','20_ideas','30_knowledge','90_system','Input'])for(const p of await vault.files(dir))snapshot[p]=await vault.read(p);
 for(const p of ['POLICY.md','REVIEW.md']){const v=await vault.read(p);if(v!==undefined)snapshot[p]=v;}
 await writeFile(out,JSON.stringify(snapshot));
 process.stdout.write(`DartのREQを受理し、名前・別名・キーワード・望む結果・やらないことの反映と重複なしを確認\nREGISTRY:${projectRegistryHash(await readProjects(config))}\n`);
}finally{await rm(root,{recursive:true,force:true});}
