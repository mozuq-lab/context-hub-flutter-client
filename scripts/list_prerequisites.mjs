// 「先に済ませること」の先の項目を、固定参照の本体がどの項目と見て、どういう状態と判断するかを書き出す（アプリの判断と比べるため）。
// 出力は [項目の置き場, 項目キー, [[先の項目のいまの置き場, いまのキー, 状態], …]] の並び。
import {mkdtemp,readFile,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {defaultConfig,Vault,locatePrerequisite,prerequisiteLists,prerequisiteState} from '../vendor/context-hub/packages/core/dist/index.js';
const [fixture,out]=process.argv.slice(2),root=await mkdtemp(join(tmpdir(),'ctx-prerequisites-'));
try{
 const config=defaultConfig(join(root,'vault'),join(root,'state')),vault=new Vault(config);await vault.init();
 const files=JSON.parse(await readFile(fixture,'utf8'));for(const[p,value]of Object.entries(files.files??files))await vault.write(p,value);
 const scopes=(await vault.files('90_system/now-items')).map(p=>p.match(/([^/]+)\.json$/)[1]);
 const {lists,resolutions,targets}=await prerequisiteLists(vault,scopes);
 const rows=[...lists].flatMap(([scope,items])=>items.filter(i=>i.after).map(i=>[scope,i.key,i.after.items.map(ref=>{
  const {scope:at,key}=locatePrerequisite(ref,lists,targets);
  return [at,key,prerequisiteState(ref,lists,resolutions,targets)];
 })]));
 await writeFile(out,JSON.stringify(rows));
}finally{await rm(root,{recursive:true,force:true});}
