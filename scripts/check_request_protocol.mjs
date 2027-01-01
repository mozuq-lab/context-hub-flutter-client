// Dartが保存したNOW項目の完了・解決報告（選択肢から決めたもの・自分の言葉で決めたものを含む）と、本人が追加する次の一手（行動）と「誤りとして外す」報告、期日・見直す日（と繰り返し）・手間の目安・場所・道具の札・連絡待ち・「いつかやる」・次に話すことの依頼、「いつかやる」の見直し、週次レビューの「見直した」、定例の回の完了・見送り、記録に聞くの問い、調べてまとめるの依頼、端末間でそろえる好み、「片付いたかも」の見送り、作業記録の下書きの見送り、下書きから作った入力、メモの続き、項目についてのメモ、メモの訂正のREQを、
// 手順・領域・整理のやり直し・「自動読み取りから外す」の依頼、先に済ませること・1日の締め（明日へのひとことを消すを含む）・取りかかり中の依頼、続いていない定例の「そのまま」の依頼、ファイルを添えたメモ（files/<受付ID>に置いたファイル）、期日の「必ず」「目安」、期間のある目標の依頼、キーワードの候補の「候補にしない」、連絡待ちの「返事が来たかも」の「違う」、任せたAIからの質問への答えと取り下げ、「やらないと決めたこと」として外す報告、ほぼ同じ行としてまとめた行を分ける依頼、決めたことの一覧へ入れる・似た未解決への返事、月と年のふりかえりのひとこと、メモを話ごとに分ける・やめる・このままでいいの依頼、AIの候補を「やらない」と断る・元に戻す依頼、反映された答えを取り消す依頼も含む。
// 固定参照の本体が受理して反映するかを検査する。fixtureには前回の出力（ファイルの対応表）も渡せる。
// 4番目の引数に stale を渡すと、古い訂正対象への訂正として本体が受付を断り、理由を記録することを確認する。
import assert from 'node:assert/strict';
import {copyFile,mkdir,mkdtemp,readFile,rm,stat,utimes,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {tmpdir} from 'node:os';
import {join,basename,dirname} from 'node:path';
import {readAnswerUndos,answerUndoKind,buildReviewIndex,readCandidateDeclines,readProjectCurrents,splitProjectCurrent,readDecisionMarks,readPeriodNotes,readMemoSplits,memoSplitState,readDecisionChecks,readItemUnfolds,readWaitReplyDismissals,readKeywordHintDismissals,readKeywordHints,parseIntake,defaultConfig,Vault,ingest,organize,MockLlm,readItemResolutions,readItemSchedules,activeSchedules,readNowItems,readHintDismissals,readGitDrafts,readRereads,rebuildDashboard,readInputs,readItemOccurrences,readAskRecords,answerPending,readResearchRecords,researchPending,requestResearch,researchPath,MockResearchAgent,readClientPreferences,readItemEfforts,readItemContexts,readItemReferences,readItemSteps,readOrganizeRetries,readOrganizeSkips,readProjectAreaChanges,readProjects,readReceipts,readItemWaits,readItemSomedays,readSomedayReviews,somedayListPath,readWeeklyReviews,weeklyReviewPath,readReferenceMarks,rebuildReferences,readReferenceIndex,readItemBlocks,readDayCloses,currentDayNote,readItemProgress,readItemAgendas,rebuildPeople,readItemRoundKeeps,readProjectMilestones,latestMilestones,readItemMilestones,readRecordRevisits,latestRevisits,readItemPromises,readItemDelegations,readItemQuestions,readItemOptions,buildHistory,readRecordExcerpts,activeExcerpts,readProjectMetrics,latestMetrics,readMetricValues,metricSeries,readProjectConcerns,latestConcerns,readGoals,latestGoals,referencesPath} from '../vendor/context-hub/packages/core/dist/index.js';
const [file,fixture,out,mode]=process.argv.slice(2),raw=await readFile(file,'utf8'),path=`Input/${basename(file)}`,packet=parseIntake(path,raw,8000);
assert.ok(['item-resolution','item-unfold','keyword-hint-dismiss','item-hint-dismiss','item-schedule','item-effort','item-contexts','item-references','item-steps','project-area','organize-retry','organize-skip','item-wait','item-someday','someday-review','weekly-review','item-occurrence','ask','research','research-cancel','client-preferences','git-draft-dismiss','reference-mark','item-blocks','day-close','item-progress','item-agenda','item-promise','item-delegation','item-answer','item-options','item-round-keep','project-milestones','item-milestone','record-revisit','record-excerpt','project-metrics','metric-value','project-concerns','goals','item-wait-reply','item-decision-check','item-decision-mark','period-note','memo-split','project-current','candidate-decline','answer-undo','capture','correct'].includes(packet.operation));
const root=await mkdtemp(join(tmpdir(),'ctx-request-protocol-'));
try{
 const config=defaultConfig(join(root,'vault'),join(root,'state')),vault=new Vault(config);await vault.init();
 // 調べてまとめるは既定で無効なので、検査では有効にする。
 if(packet.operation==='research'||packet.operation==='research-cancel')config.research={...config.research,enabled:true};
 const files=JSON.parse(await readFile(fixture,'utf8'));for(const[p,value]of Object.entries(files.files??files))await vault.write(p,value);
 const resolutionsBefore=(await readItemResolutions(vault)).length;
 // 整理のやり直しは、整理に失敗したメモにだけ頼める。fixtureの整理済みのメモを、Dartが見た試行回数で失敗したことにする。
 if(packet.operation==='organize-retry'){
  const receiptPath=`90_system/receipts/${packet.input_id}.json`,receipt=JSON.parse(await vault.read(receiptPath));
  await vault.write(receiptPath,JSON.stringify({...receipt,status:'failed',attempts:packet.attempts,result:null,writes:[],error:'検査用の失敗'},null,2)+'\n');
 }
 // ファイルを添えた依頼は、Dartが依頼の隣（files/<受付ID>）に置いたファイルを、Vaultの受け渡し場所（Input/files/<受付ID>）へ移す。
 const transport=packet.attachment?await vault.path(`Input/files/${packet.request_id}`):undefined;
 if(transport){await mkdir(dirname(transport),{recursive:true});await copyFile(join(dirname(file),'files',packet.request_id),transport);await utimes(transport,new Date(0),new Date(0));}
 // 取り消す依頼は、Dartが指した調べた結果のIDで、調べ待ちの依頼を置いておく（本体の記録の形のまま、IDだけを付け替える）。
 if(packet.operation==='research-cancel'){
  const asked=await requestResearch(config,{question:'取り消す調べもの',source:'cli'}),record=JSON.parse(await vault.read(researchPath(asked.researchId)));
  await vault.remove(researchPath(asked.researchId));await vault.write(researchPath(packet.research_id),JSON.stringify({...record,id:packet.research_id},null,2)+'\n');
 }
 await vault.create(path,raw);await utimes(await vault.path(path),new Date(0),new Date(0));
 if(mode==='stale'){
  // 古い訂正対象は受け付けず、最新の訂正IDを理由に残す。再受付でも重複して記録しない。
  assert.equal(packet.operation,'correct');
  const first=await ingest(config);assert.equal(first.accepted,0);assert.equal(first.rejected,1);
  const again=await ingest(config);assert.equal(again.accepted,0);assert.equal(again.rejected,0);
  assert.equal(await vault.read(`90_system/intake/${packet.request_id}.json`),undefined);
  const chain=(await readInputs(config)).filter(i=>i.kind==='correction'&&i.corrects_input_id===packet.target_id);
  assert.equal(chain.length,1);
  const errors=await vault.files('90_system/intake-errors');
  const reasons=await Promise.all(errors.map(async p=>JSON.parse(await vault.read(p))));
  assert.ok(reasons.some(e=>e.path===path&&e.reason?.code==='stale-correction-target'&&e.reason.latest_input_id===chain[0].id));
 }else{
 assert.equal((await ingest(config)).accepted,1);const again=await ingest(config);assert.equal(again.accepted,0);assert.equal(again.rejected,0);assert.ok(again.deduped>=1);
 const ack=JSON.parse(await vault.read(`90_system/intake/${packet.request_id}.json`));
 if(packet.operation==='correct'){
  // 訂正は元の原文を残し、Dartが書いた全文をそのまま訂正原文にする。
  const inputs=await readInputs(config),saved=inputs.find(i=>i.id===ack.result.inputId);
  assert.equal(saved.kind,'correction');assert.equal(saved.corrects_input_id,packet.target_id);assert.equal(saved.text,packet.text);assert.equal(saved.source,packet.source);
  assert.ok(inputs.some(i=>i.id===packet.target_id));
 }else if(packet.operation==='item-resolution'){
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,action:ack.result.action,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,action:packet.action,deduped:false});
  assert.equal((await readItemResolutions(vault)).length,resolutionsBefore+1);
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.equal(item.resolution?.id??null,packet.action==='reopen'?null:ack.result.resolutionId);
  if(packet.action==='exclude'){
   // 誤りとして外した項目は、完了・解決とは別に、理由と一言を付けて項目一覧に残る。
   assert.deepEqual({action:item.resolution.action,reason:item.resolution.reason,note:item.resolution.note,line:item.resolution.not_doing_line},{action:'exclude',reason:packet.reason,note:packet.note,line:packet.not_doing_line});
   // 読み違いは、次の整理でメモを読み直した記録が残り、外した項目は戻せるよう一覧に残る。
   if(packet.reason==='misread'){
    await organize(config,new MockLlm());
    assert.equal((await readRereads(vault)).records.get(item.input_id)?.status,'reread');
    assert.equal((await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key)?.resolution?.id,ack.result.resolutionId);
   }
  }else assert.equal(item.resolution?.action,undefined);
  if(packet.check_on!==undefined){
   // 答え合わせの日を付けた解決は、同じ解決の記録IDの答え合わせの記録を残す（NOWには載せない）。
   const check=(await readDecisionChecks(vault)).records.find(r=>r.resolution===ack.result.resolutionId);
   assert.deepEqual({check_on:check.check_on,outcome:check.outcome,item:check.item_key},{check_on:packet.check_on,outcome:null,item:packet.item_key});
   assert.ok(!(await vault.read(`10_projects/${packet.project_id}/NOW.md`)).includes(packet.check_on));
  }
  if(packet.chosen!==undefined){
   // 選択肢から決めた解決は、選んだ名前・理由と解決の記録IDを選択肢の記録に残し、経緯に「◯◯にした」と載る。
   const decided=(await readItemOptions(vault)).records.find(r=>r.decision?.resolution===ack.result.resolutionId);
   assert.deepEqual({chosen:decided.decision.chosen,reason:decided.decision.reason??null,event:decided.source_event_id},{chosen:packet.chosen,reason:packet.decision_reason??null,event:packet.request_id});
   assert.ok((await buildHistory(config,packet.project_id)).includes(`「${packet.chosen}」にした`));
  }
  if(packet.decided!==undefined){
   // 自分の言葉で決めた解決は、決めたこと・理由・並んでいた選択肢（見送った案）を解決の記録に残し、経緯に「◯◯にした」と載る。
   // 選択肢の記録は足さず、NOWには載せない。
   const listed=JSON.parse(files[`90_system/now-items/${packet.project_id}.json`]??(files.files??{})[`90_system/now-items/${packet.project_id}.json`]).items.find(i=>i.key===packet.item_key);
   const record=(await readItemResolutions(vault)).find(r=>r.id===ack.result.resolutionId);
   assert.deepEqual({text:record.decided.text,reason:record.decided.reason??null,passed:record.decided.passed??[]},{text:packet.decided,reason:packet.decision_reason??null,passed:(listed.options?.list??[]).map(o=>o.label)});
   assert.ok(!(await readItemOptions(vault)).records.some(r=>r.decision?.resolution===ack.result.resolutionId));
   assert.ok((await buildHistory(config,packet.project_id)).includes(`「${packet.decided}」にした`));
   assert.ok(!(await vault.read(`10_projects/${packet.project_id}/NOW.md`)).includes(packet.decided));
  }
 }else if(packet.operation==='item-schedule'){
  // 変更後の全体（期日と見直す日）がそのまま記録され、NOWの項目一覧に反映される。両方nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemSchedules(vault)).records.find(r=>r.id===ack.result.scheduleId);
  assert.deepEqual({due:record.due,review_after:record.review_after,source:record.source},{due:packet.due,review_after:packet.review_after,source:packet.source});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  const clearing=packet.due===null&&packet.review_after===null;
  // 繰り返しを省いた依頼は今の繰り返しを保ち、添えた依頼はそのとおりにする（毎月は期日の日を覚える）。
  // 曜日を外す依頼（weekdays: null）は、曜日のない繰り返しとして記録される。
  const sent=packet.repeat?(({weekdays,...base})=>weekdays?{...base,weekdays}:base)(packet.repeat):packet.repeat;
  if(packet.repeat!==undefined)assert.deepEqual(record.repeat??null,sent&&packet.due?{...sent,...(sent.unit==='month'?{day:Number(packet.due.slice(8))}:{})}:null);
  // 項目一覧では、曜日の指定をrepeatの外（scheduleのweekdays）に書く（曜日を知らない版のアプリがrepeatを読めるように）。
  const listed=(()=>{if(!record.repeat)return {};const {weekdays,...base}=record.repeat;return {repeat:base,...(weekdays?{weekdays}:{})};})();
  // 必ず・目安は、送った依頼はそのとおりに（nullなら外す）、省いた依頼は前の値を保つ。期日のない記録には付かない。
  if(packet.firmness!==undefined)assert.equal(record.firmness??null,packet.due?packet.firmness:null);
  assert.deepEqual(item.schedule,clearing?null:{id:record.id,due:packet.due,review_after:packet.review_after,...listed,...(record.firmness?{firmness:record.firmness}:{})});
  assert.equal(activeSchedules((await readItemSchedules(vault)).records).has(packet.item_key),!clearing);
 }else if(packet.operation==='item-effort'){
  // 変更後の目安がそのまま記録され、NOWの項目一覧に反映される。nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemEfforts(vault)).records.find(r=>r.id===ack.result.effortId);
  assert.deepEqual({effort:record.effort,source:record.source,event:record.source_event_id},{effort:packet.effort,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.equal(item.effort??null,packet.effort);
 }else if(packet.operation==='item-contexts'){
  // 変更後の札の全体がそのまま記録され、項目一覧とNOWの行末（@札）に反映される。nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemContexts(vault)).records.find(r=>r.id===ack.result.contextId);
  assert.deepEqual({contexts:record.contexts,source:record.source,event:record.source_event_id},{contexts:packet.contexts,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.contexts??null,packet.contexts);
  if(packet.contexts&&packet.project_id!=='_unassigned')assert.ok((await vault.read(`10_projects/${packet.project_id}/NOW.md`)).includes(packet.contexts.map(t=>`@${t}`).join(' ')));
 }else if(packet.operation==='item-references'){
  // 変更後の資料の全体がそのまま記録され、項目一覧に反映される。NOWの行末には件数だけが載る（名前とURLは載らない）。nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemReferences(vault)).records.find(r=>r.id===ack.result.referenceId);
  assert.deepEqual({references:record.references,source:record.source,event:record.source_event_id},{references:packet.references,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.references??null,packet.references);
  if(packet.references&&packet.project_id!=='_unassigned'){const now=await vault.read(`10_projects/${packet.project_id}/NOW.md`);assert.ok(now.includes(`資料${packet.references.length}件`));for(const r of packet.references)if(r.url)assert.ok(!now.includes(r.url));}
 }else if(packet.operation==='item-steps'){
  // 変更後の手順の全体がそのまま記録され、項目一覧とNOWの行末（今の手順）に反映される。nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemSteps(vault)).records.find(r=>r.id===ack.result.stepsId);
  assert.deepEqual({steps:record.steps,source:record.source,event:record.source_event_id},{steps:packet.steps,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.steps?{items:item.steps.items,done:item.steps.done}:null,packet.steps);
  if(packet.steps&&packet.project_id!=='_unassigned'&&packet.steps.done<packet.steps.items.length)assert.ok((await vault.read(`10_projects/${packet.project_id}/NOW.md`)).includes(`手順 ${packet.steps.done+1}/${packet.steps.items.length}: `));
 }else if(packet.operation==='item-blocks'){
  // 変更後の先の項目の全体が、付けた時の欄・本文と一緒に記録され、項目一覧のafterとNOWの行末（件数）に反映される。nullなら外す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemBlocks(vault)).records.find(r=>r.id===ack.result.blocksId);
  assert.deepEqual({after:record.after?.map(a=>({project_id:a.project_id,item_key:a.item_key}))??null,source:record.source,event:record.source_event_id},{after:packet.after,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.after?item.after.items.map(a=>({project_id:a.project_id,item_key:a.item_key})):null,packet.after);
  if(packet.after)assert.ok((await vault.read(`10_projects/${packet.project_id}/NOW.md`)).includes(`先に済ませること ${packet.after.length}件`));
 }else if(packet.operation==='day-close'){
  // 締めは日とひとこと（本文。空ならなし）を記録し、ひとことはHOMEの先頭に出る。消す依頼は表示中のひとことを外す。
  assert.deepEqual({action:ack.result.action,deduped:ack.result.deduped},{action:packet.action,deduped:false});
  const {records}=await readDayCloses(vault),record=records.find(r=>r.id===ack.result.dayCloseId);
  assert.equal(record.source_event_id,packet.request_id);
  if(packet.action==='close'){
   assert.deepEqual({on:record.on,note:record.note},{on:packet.on,note:packet.text.trim()?packet.text.replace(/\s+$/,''):null});
   await rebuildDashboard(config);
   if(record.note)assert.ok((await vault.read('HOME.md')).includes(`> ${record.note.split('\n')[0]}`));
  }else{
   assert.equal(record.close_id,packet.close_id);
   assert.equal(currentDayNote(records),undefined);
  }
 }else if(packet.operation==='project-area'){
  // 確認したproject.mdのhashに結び付けて、領域だけが書き換わる（nullなら外す）。登録簿の欄は変わらない。
  assert.deepEqual({projectId:ack.result.projectId,area:ack.result.area,deduped:ack.result.deduped},{projectId:packet.project_id,area:packet.area,deduped:false});
  const change=(await readProjectAreaChanges(vault)).records.find(r=>r.id===ack.result.areaChangeId);
  assert.deepEqual({to:change.to,before:change.before_hash,source:change.source,event:change.source_event_id},{to:packet.area,before:packet.project_hash,source:packet.source,event:packet.request_id});
  assert.equal((await readProjects(config)).find(p=>p.id===packet.project_id).area??null,packet.area);
 }else if(packet.operation==='organize-retry'){
  // やり直しの記録ができ、次の整理でそのメモだけをもう一度試して整理済みになる。
  assert.deepEqual({inputId:ack.result.inputId,deduped:ack.result.deduped},{inputId:packet.input_id,deduped:false});
  const record=(await readOrganizeRetries(vault)).records.find(r=>r.id===ack.result.retryId);
  assert.deepEqual({input:record.input_id,attempts:record.attempts,event:record.source_event_id},{input:packet.input_id,attempts:packet.attempts,event:packet.request_id});
  const tried=await organize(config,new MockLlm());
  assert.deepEqual(tried.inputIds,[packet.input_id]);
  assert.deepEqual(((await readReceipts(config)).find(r=>r.input_id===packet.input_id)),{...(await readReceipts(config)).find(r=>r.input_id===packet.input_id),status:'organized',attempts:packet.attempts+1});
 }else if(packet.operation==='organize-skip'){
  // 判断がそのまま記録される。次の整理で読まれるかは、最後に確かめる。
  assert.deepEqual({inputId:ack.result.inputId,action:ack.result.action,deduped:ack.result.deduped},{inputId:packet.input_id,action:packet.action,deduped:false});
  const record=(await readOrganizeSkips(vault)).records.find(r=>r.id===ack.result.skipId);
  assert.deepEqual({input:record.input_id,action:record.action,event:record.source_event_id},{input:packet.input_id,action:packet.action,event:packet.request_id});
 }else if(packet.operation==='item-wait'){
  // 変更後の印（相手と頼んだ日）がそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには相手の名前を載せない。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemWaits(vault)).records.find(r=>r.id===ack.result.waitId);
  assert.deepEqual({waiting:record.waiting,source:record.source,event:record.source_event_id},{waiting:packet.waiting,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.waiting??null,packet.waiting?{id:record.id,...packet.waiting}:null);
  if(packet.waiting?.who){
   for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(packet.waiting.who));
  }
 }else if(packet.operation==='item-agenda'){
  // 話す相手がそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには相手を載せず、その人の画面の先頭にまとまる。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemAgendas(vault)).records.find(r=>r.id===ack.result.agendaId);
  assert.deepEqual({person:record.person,source:record.source,event:record.source_event_id},{person:packet.person,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.agenda??null,packet.person?{id:record.id,person:packet.person}:null);
  if(packet.person){
   for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(packet.person));
   // 人の画面は本体の周期処理（cycle）で作り直される。
   await rebuildPeople(config);
   assert.match(await vault.read(`40_people/${packet.person}/SUMMARY.md`),/^## 次に話すこと（1件）$/m);
  }
 }else if(packet.operation==='item-promise'){
  // 頼まれたこと（頼まれた日と相手）がそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには相手を載せず、登録した人ならその人の画面の先頭にまとまる。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemPromises(vault)).records.find(r=>r.id===ack.result.promiseId);
  assert.deepEqual({promise:record.promise,source:record.source,event:record.source_event_id},{promise:packet.promise,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.promise??null,packet.promise?{id:record.id,...packet.promise}:null);
  const name=packet.promise?.who??packet.promise?.person;
  if(name){
   for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(name));
  }
  if(packet.promise?.person){
   await rebuildPeople(config);
   assert.match(await vault.read(`40_people/${packet.promise.person}/SUMMARY.md`),/^## この人に頼まれていること（1件）$/m);
  }
 }else if(packet.operation==='item-delegation'){
  // AIに任せた日・相手・ひとことがそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには相手とひとことを載せず、HOMEの「AIに任せた」にまとまる。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemDelegations(vault)).records.find(r=>r.id===ack.result.delegationId);
  assert.deepEqual({delegation:record.delegation,source:record.source,event:record.source_event_id},{delegation:packet.delegation,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.delegation??null,packet.delegation?{id:record.id,...packet.delegation}:null);
  for(const text of [packet.delegation?.to,packet.delegation?.note].filter(Boolean)){
   for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(text));
  }
  if(packet.delegation){
   await rebuildDashboard(config);
   assert.match(await vault.read('HOME.md'),/^### AIに任せた（1件）$/m);
  }
 }else if(packet.operation==='item-answer'){
  // 任されたAIの質問への答え（本文のまま）か取り下げが記録され、項目一覧に反映される。NOW.mdには質問も答えも載らず、HOMEの「AIからの質問」からは消える。
  const state=packet.action==='dismiss'?'dismissed':'answered',answer=packet.action==='dismiss'?null:packet.text.trim();
  assert.deepEqual(ack.result,{projectId:packet.project_id,itemKey:packet.item_key,questionId:packet.question_id,state,deduped:false});
  const record=(await readItemQuestions(vault)).records.find(r=>r.source_event_id===packet.request_id);
  assert.deepEqual({ask:record.question.ask_id,state:record.question.state,answer:record.question.answer??null,source:record.source},{ask:packet.question_id,state,answer,source:packet.source});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.question,{id:record.id,...record.question});
  for(const text of [record.question.text,answer].filter(Boolean)) for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(text));
  await rebuildDashboard(config);
  assert.ok(!(await vault.read('HOME.md')).includes('### AIからの質問'));
 }else if(packet.operation==='item-options'){
  // 変更後の選択肢の並びがそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには個数だけを載せ、名前・良い点・気になる点は載せない。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemOptions(vault)).records.find(r=>r.id===ack.result.optionsId);
  assert.deepEqual({list:record.options?.list??null,source:record.source,event:record.source_event_id},{list:packet.options,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.options?.list??null,packet.options);
  const nows=(await vault.files('10_projects')).filter(p=>p.endsWith('/NOW.md'));
  for(const o of packet.options??[]){
   for(const text of [o.label,o.pros,o.cons].filter(Boolean)) for(const p of nows) assert.ok(!(await vault.read(p)).includes(text));
  }
  if(packet.options){
   const now=await vault.read(nows.find(p=>p.includes(packet.project_id)));
   assert.ok(now.includes(`選択肢${packet.options.length}個`));
  }
 }else if(packet.operation==='project-milestones'){
  // 変更後の並び全体がそのまま今の並びになる。新しく足した節目にはIDが付き、既にある節目はIDを保つ。
  assert.deepEqual({projectId:ack.result.projectId,deduped:ack.result.deduped},{projectId:packet.project_id,deduped:false});
  const {records}=await readProjectMilestones(vault),latest=latestMilestones(records,packet.project_id);
  assert.equal(latest.id,ack.result.milestonesId);assert.equal(latest.base,packet.base);assert.equal(latest.source_event_id,packet.request_id);
  assert.deepEqual(latest.milestones.map(m=>m.id),ack.result.milestoneIds);
  assert.deepEqual(latest.milestones.map(m=>({title:m.title,target:m.target??null,passed_on:m.passed_on??null,note:m.note??null})),packet.milestones.map(m=>({title:m.title,target:m.target??null,passed_on:m.passed_on??null,note:m.note??null})));
  packet.milestones.forEach((m,i)=>{if(m.id)assert.equal(latest.milestones[i].id,m.id);});
 }else if(packet.operation==='project-current'){
  // 本人が書いた現在地は、1行ずつそのまま記録に残り、NOWの現在地の先頭と項目一覧に載る。空の本文は下げる依頼。
  const lines=splitProjectCurrent(packet.text);
  assert.deepEqual({projectId:ack.result.projectId,cleared:ack.result.cleared,deduped:ack.result.deduped},{projectId:packet.project_id,cleared:lines.length===0,deduped:false});
  const latest=(await readProjectCurrents(vault)).records.filter(r=>r.project_id===packet.project_id).at(-1);
  assert.deepEqual({id:latest.id,lines:latest.lines,base:latest.base,event:latest.source_event_id},{id:ack.result.currentId,lines,base:packet.base,event:packet.request_id});
  const listed=await readNowItems(vault,packet.project_id);assert.deepEqual(listed.current?.lines??[],lines);assert.equal(listed.current_draft,undefined);
  const now=await vault.read(`10_projects/${packet.project_id}/NOW.md`);
  assert.equal(now.split('\n').filter(l=>l.startsWith('- 本人が書いた（')).length,lines.length);
 }else if(packet.operation==='item-milestone'){
  // 振り分けがそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdには節目を載せない。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemMilestones(vault)).records.find(r=>r.id===ack.result.itemMilestoneId);
  assert.deepEqual({milestone:record.milestone,source:record.source,event:record.source_event_id},{milestone:packet.milestone,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.milestone??null,packet.milestone?{id:record.id,milestone:packet.milestone}:null);
 }else if(packet.operation==='record-revisit'){
  // 元の記録に予約（または外した記録）が付く。判断した日時は依頼の日時。
  const {records}=await readRecordRevisits(vault),record=records.find(r=>r.id===ack.result.revisitId);
  assert.deepEqual({on:record.on,note:record.note??null,reason:record.reason??null,event:record.source_event_id},{on:packet.on,note:packet.note??null,reason:packet.reason??null,event:packet.request_id});
  assert.equal(record.input_id,ack.result.inputId);
  assert.equal(latestRevisits(records).get(record.input_id).id,record.id);
 }else if(packet.operation==='record-excerpt'){
  // 足すときは本文の文がそのまま抜き書きになり、REFERENCES.mdに載る（プロジェクトを選んだとき）。外すときは外す記録が付き、今の抜き書きから消える。
  const {records}=await readRecordExcerpts(vault),active=activeExcerpts(records);
  assert.deepEqual({action:ack.result.action,deduped:ack.result.deduped},{action:packet.action,deduped:false});
  if(packet.action==='add'){
   const record=records.find(r=>r.id===ack.result.excerptId);
   assert.deepEqual({action:record.action,quote:record.quote,note:record.note??null,project:record.project??null,input:record.input_id,event:record.source_event_id},{action:'add',quote:packet.text.trim().normalize('NFC'),note:packet.note??null,project:packet.project??null,input:ack.result.inputId,event:packet.request_id});
   assert.ok(active.has(record.id));
   if(packet.project){
    await rebuildReferences(config);
    const text=await vault.read(referencesPath(packet.project));
    assert.match(text,/^## 抜き書き（1件）$/m);
   }
  }else{
   assert.equal(ack.result.excerptId,packet.excerpt_id);
   assert.ok(records.some(r=>r.action==='remove'&&r.removes===packet.excerpt_id&&r.source_event_id===packet.request_id));
   assert.ok(!active.has(packet.excerpt_id));
  }
 }else if(packet.operation==='project-metrics'){
  // 変更後の並び全体がそのまま今の並びになる。新しく足した数字にはIDが付き、既にある数字はIDを保つ。
  assert.deepEqual({projectId:ack.result.projectId,deduped:ack.result.deduped},{projectId:packet.project_id,deduped:false});
  const {records}=await readProjectMetrics(vault),latest=latestMetrics(records,packet.project_id);
  assert.equal(latest.id,ack.result.metricsId);assert.equal(latest.base,packet.base);assert.equal(latest.source_event_id,packet.request_id);
  assert.deepEqual(latest.metrics.map(m=>m.id),ack.result.metricIds);
  const shape=m=>({name:m.name,unit:m.unit??null,direction:m.direction,target:m.target??null,target_on:m.target_on??null});
  assert.deepEqual(latest.metrics.map(shape),packet.metrics.map(shape));
  packet.metrics.forEach((m,i)=>{if(m.id)assert.equal(latest.metrics[i].id,m.id);});
 }else if(packet.operation==='project-concerns'){
  // 変更後の並び全体がそのまま今の並びになる。新しく足した懸念にはIDが付き、既にある懸念はIDを保つ。閉じた懸念はclosedに残る。
  assert.deepEqual({projectId:ack.result.projectId,deduped:ack.result.deduped},{projectId:packet.project_id,deduped:false});
  const {records}=await readProjectConcerns(vault),latest=latestConcerns(records,packet.project_id);
  assert.equal(latest.id,ack.result.concernsId);assert.equal(latest.base,packet.base);assert.equal(latest.source_event_id,packet.request_id);
  assert.deepEqual(latest.concerns.map(c=>c.id),ack.result.concernIds);
  const shape=c=>({text:c.text,sign:c.sign??null,prep:c.prep??null,weight:c.weight,review_on:c.review_on??null});
  assert.deepEqual(latest.concerns.map(shape),packet.concerns.map(shape));
  packet.concerns.forEach((c,i)=>{if(c.id)assert.equal(latest.concerns[i].id,c.id);if(c.reviewed)assert.ok(latest.concerns[i].reviewed_on);});
  assert.deepEqual(latest.closed.map(c=>({id:c.id,outcome:c.outcome})),(packet.closed??[]).map(c=>({id:c.id,outcome:c.outcome})));
 }else if(packet.operation==='item-unfold'){
  // 分けた行は記録に残り、以後その行をまとめない。置き場の項目一覧は作り直され、分けた行はまとめに出ない。
  assert.deepEqual({scope:ack.result.scope,key:ack.result.key,deduped:ack.result.deduped},{scope:packet.project_id,key:packet.item_key,deduped:false});
  const {records,problems}=await readItemUnfolds(vault),record=records.find(r=>r.id===ack.result.unfoldId);
  assert.deepEqual(problems,[]);assert.equal(record.scope,packet.project_id);assert.equal(record.key,packet.item_key);assert.equal(record.source_event_id,packet.request_id);
  if(packet.project_id!=='_policies'){const items=await readNowItems(vault,packet.project_id);assert.ok(!(items.folds??[]).some(f=>f.key===packet.item_key));}
 }else if(packet.operation==='keyword-hint-dismiss'){
  // 「候補にしない」は記録に残り、候補の一覧（候補がなくても空の一覧）が作り直される。
  assert.deepEqual({projectId:ack.result.projectId,term:ack.result.term,deduped:ack.result.deduped},{projectId:packet.project_id,term:packet.term,deduped:false});
  const {records,problems}=await readKeywordHintDismissals(vault),record=records.find(r=>r.id===ack.result.dismissalId);
  assert.deepEqual(problems,[]);assert.equal(record.term,packet.term);assert.equal(record.project_id,packet.project_id);assert.equal(record.source_event_id,packet.request_id);
  assert.ok(await readKeywordHints(vault));
 }else if(packet.operation==='item-decision-check'){
  // 答え合わせの答えは、同じ解決の記録IDの記録として残り、経緯に「→ …後: よかった」と載る。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,resolutionId:ack.result.resolutionId,outcome:ack.result.outcome,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,resolutionId:packet.resolution_id,outcome:packet.outcome,deduped:false});
  const record=(await readDecisionChecks(vault)).records.find(r=>r.id===ack.result.decisionCheckId);
  assert.deepEqual({outcome:record.outcome,note:record.note??null,check_on:packet.check_on??record.check_on,event:record.source_event_id},{outcome:packet.outcome,note:packet.note??null,check_on:record.check_on,event:packet.request_id});
  await rebuildDashboard(config);
  if(packet.outcome!=='unsure')assert.ok((await buildHistory(config,packet.project_id)).includes('答え合わせ:'));
 }else if(packet.operation==='item-decision-mark'){
  // 一覧へ入れる・外す、似た未解決への返事は、決めた解決の記録IDに結び付いた記録になる。項目は変えない。
  assert.deepEqual({projectId:ack.result.projectId,resolutionId:ack.result.resolutionId,action:ack.result.action,deduped:ack.result.deduped},{projectId:packet.project_id,resolutionId:packet.resolution_id,action:packet.action,deduped:false});
  const {records,problems}=await readDecisionMarks(vault),record=records.find(r=>r.id===ack.result.decisionMarkId);
  assert.deepEqual(problems,[]);assert.deepEqual({action:record.action,item:record.item_key??null,event:record.source_event_id},{action:packet.action,item:packet.item_key??null,event:packet.request_id});
 }else if(packet.operation==='period-note'){
  // ひとことは期間ごとの記録に残る。空の本文は、前のひとことを消した記録になる。
  const note=packet.text.trim()?packet.text.replace(/\s+$/,''):null;
  assert.deepEqual({period:ack.result.period,cleared:ack.result.cleared,deduped:ack.result.deduped},{period:packet.period,cleared:note===null,deduped:false});
  const {records,problems}=await readPeriodNotes(vault),record=records.find(r=>r.id===ack.result.periodNoteId);
  assert.deepEqual(problems,[]);assert.deepEqual({period:record.period,note:record.note,event:record.source_event_id},{period:packet.period,note,event:packet.request_id});
 }else if(packet.operation==='memo-split'){
  // 分けると話ごとのメモができ、元のメモは原文のまま残って集計から外れる。やめると戻る。「このままでいい」は印だけを消す。
  assert.deepEqual({action:ack.result.action,inputId:ack.result.inputId,deduped:ack.result.deduped},{action:packet.action,inputId:packet.input_id,deduped:false});
  const {records,problems}=await readMemoSplits(vault),state=memoSplitState(records),inputs=await readInputs(config);
  assert.deepEqual(problems,[]);assert.ok(inputs.some(i=>i.id===packet.input_id));
  if(packet.action==='split'){
   const source=inputs.find(i=>i.id===packet.text_input_id),parts=ack.result.partIds.map(id=>inputs.find(i=>i.id===id));
   assert.deepEqual(parts.map(p=>p.text),packet.parts.map(p=>source.text.slice(p.start,p.end).trim()));
   assert.deepEqual(parts.map(p=>p.project??null),packet.parts.map(p=>p.project??null));
   assert.ok(state.splits.has(packet.input_id));
  }else if(packet.action==='undo')assert.ok(!state.splits.has(packet.input_id));
  else assert.ok(state.kept.has(packet.input_id));
 }else if(packet.operation==='candidate-decline'){
  // 断った候補は「提案」・未解決・プロジェクト未定の一覧から消え、断った候補の一覧に残る。戻すと、同じキーで元の一覧に戻る。
  const declining=packet.action==='decline';
  assert.deepEqual({action:ack.result.action,candidates:ack.result.candidates,skipped:ack.result.skipped,deduped:ack.result.deduped},{action:packet.action,candidates:packet.candidates,skipped:[],deduped:false});
  const {records,problems}=await readCandidateDeclines(vault),record=records.find(r=>r.id===ack.result.declineId);
  assert.deepEqual(problems,[]);assert.deepEqual({action:record.action,source:record.source,event:record.source_event_id},{action:packet.action,source:packet.source,event:packet.request_id});
  for(const t of packet.candidates){
   const list=await readNowItems(vault,t.project_id);
   assert.deepEqual({listed:[...(list.proposals??[]),...list.items].some(i=>i.key===t.item_key),declined:(list.declined??[]).some(d=>d.key===t.item_key)},{listed:!declining,declined:declining});
  }
 }else if(packet.operation==='answer-undo'){
  // 答えの記録は消さずに、取り消した記録を足す。項目の答えは前の様子に戻り、外した候補は、同じ中身の新しい候補として並び直す。
  const kind=answerUndoKind(packet.answer_id),was=files.files??files,{projectId,itemKey}=ack.result;
  assert.deepEqual({answerId:ack.result.answerId,kind:ack.result.kind,deduped:ack.result.deduped},{answerId:packet.answer_id,kind,deduped:false});
  const {records,problems}=await readAnswerUndos(vault),undo=records.get(packet.answer_id);
  assert.deepEqual(problems,[]);assert.deepEqual({source:undo.source,event:undo.source_event_id,project:undo.project_id,item:undo.item_key},{source:packet.source,event:packet.request_id,project:projectId,item:itemKey});
  const answered=Object.keys(was).filter(p=>p.startsWith('90_system/')&&p.includes(packet.answer_id));
  for(const p of answered)assert.equal(await vault.read(p),was[p]);
  if(ack.result.candidates){
   const {items}=await buildReviewIndex(config);
   for(const {from,to} of ack.result.candidates){
    const a=items.find(i=>i.id===from),b=items.find(i=>i.id===to);
    assert.deepEqual({status:a.status,as:a.undoneAs},{status:'rejected',as:to});
    assert.deepEqual({status:b.status,of:b.undoOf,title:b.title,claim:b.claim},{status:'pending',of:from,title:a.title,claim:a.claim});
   }
  }else{
   const item=(await readNowItems(vault,projectId)).items.find(i=>i.key===itemKey);
   // 「関係ありそうなメモ」への答えなら、つながりがまた載る（引き取った項目にも、片付けて戻した項目にも）。
   const relation=JSON.parse(was['90_system/item-relations.json']??'{"relations":[]}').relations.find(r=>r.dismissal_id===packet.answer_id);
   if(relation)assert.ok((await readNowItems(vault,projectId)).items.some(i=>i.related?.some(r=>r.input_id===relation.memo_id)));
   // 片付けて元の欄に戻した項目には、戻すより前に読み取ったメモの「片付いたかも」は、もう出ない。
   else if(kind==='hint')assert.equal((item.hints??[]).length>0,!Object.entries(was).some(([p,v])=>p.startsWith('90_system/item-resolutions/')&&(({action,item_key})=>action==='reopen'&&item_key===itemKey)(JSON.parse(v))));
   else if(kind==='wait-reply')assert.ok(!(await readWaitReplyDismissals(vault)).records.some(r=>r.id===packet.answer_id));
   else if(kind==='occurrence'){
    const round=JSON.parse(was[answered.find(p=>p.endsWith(`/${packet.answer_id}.json`))]);
    assert.deepEqual([item.schedule.due,ack.result.due],[round.due,round.due]);
    assert.ok(!(await readItemOccurrences(vault)).records.some(r=>r.id===packet.answer_id));
   }else assert.equal((await readDecisionChecks(vault)).records.filter(r=>r.item_key===itemKey).at(-1).outcome,null);
  }
 }else if(packet.operation==='item-wait-reply'){
  // 「返事が来たかも」の「違う」は、項目とメモの組の記録に残り、一覧が作り直される。連絡待ちの印は変えない。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,inputId:ack.result.inputId,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,inputId:packet.input_id,deduped:false});
  const {records,problems}=await readWaitReplyDismissals(vault),record=records.find(r=>r.id===ack.result.dismissalId);
  assert.deepEqual(problems,[]);assert.equal(record.input_id,packet.input_id);assert.equal(record.item_key,packet.item_key);assert.equal(record.source_event_id,packet.request_id);
  assert.ok((await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key)?.waiting);
 }else if(packet.operation==='goals'){
  // 変更後の並び全体がそのまま今の並びになる。新しく足した目標にはIDが付き、既にある目標はIDを保つ。閉じた目標はclosedに残る。
  assert.equal(ack.result.deduped,false);
  const {records}=await readGoals(vault),latest=latestGoals(records);
  assert.equal(latest.id,ack.result.goalsId);assert.equal(latest.base,packet.base);assert.equal(latest.source_event_id,packet.request_id);
  assert.deepEqual(latest.goals.map(g=>g.id),ack.result.goalIds);
  const shape=g=>({title:g.title,done_when:g.done_when??null,start:g.start,end:g.end,project_ids:g.project_ids});
  assert.deepEqual(latest.goals.map(shape),packet.goals.map(shape));
  packet.goals.forEach((g,i)=>{if(g.id)assert.equal(latest.goals[i].id,g.id);});
  assert.deepEqual(latest.closed.map(c=>({id:c.id,outcome:c.outcome,note:c.note??null})),(packet.closed??[]).map(c=>({id:c.id,outcome:c.outcome,note:c.note??null})));
 }else if(packet.operation==='metric-value'){
  // 値（またはその日の取り消し）がそのまま記録され、その日の値になる。
  assert.deepEqual({projectId:ack.result.projectId,metric:ack.result.metric,on:ack.result.on,value:ack.result.value,deduped:ack.result.deduped},{projectId:packet.project_id,metric:packet.metric,on:packet.on,value:packet.value,deduped:false});
  const {records}=await readMetricValues(vault),record=records.find(r=>r.id===ack.result.valueId);
  assert.deepEqual({value:record.value,note:record.note??null,on:record.on,event:record.source_event_id},{value:packet.value,note:packet.note??null,on:packet.on,event:packet.request_id});
  const day=metricSeries(records,packet.metric).find(p=>p.on===packet.on);
  assert.deepEqual(day?{value:day.value,note:day.note}:null,packet.value===null?null:{value:packet.value,note:packet.note??null});
 }else if(packet.operation==='item-progress'){
  // 変更後の印（始めた日とひとこと）がそのまま記録され、項目一覧に反映される。nullなら外す。NOW.mdにはひとことを載せない。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemProgress(vault)).records.find(r=>r.id===ack.result.progressId);
  assert.deepEqual({progress:record.progress,source:record.source,event:record.source_event_id},{progress:packet.progress,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.progress?{since:item.progress.since,note:item.progress.note}:null,packet.progress?{since:packet.progress.since,note:packet.progress.note}:null);
  if(packet.progress) assert.equal(item.progress.id,record.id);
  if(packet.progress?.note){
   for(const p of await vault.files('10_projects')) if(p.endsWith('/NOW.md')) assert.ok(!(await vault.read(p)).includes(packet.progress.note));
  }
 }else if(packet.operation==='item-someday'){
  // 移した日と見直した日がそのまま記録され、項目一覧に反映される。nullなら戻す。移した項目は「いつかやる」の一覧に並ぶ。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemSomedays(vault)).records.find(r=>r.id===ack.result.somedayId);
  assert.deepEqual({someday:record.someday,source:record.source,event:record.source_event_id},{someday:packet.someday,source:packet.source,event:packet.request_id});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual(item.someday??null,packet.someday?{id:record.id,since:packet.someday.since,reviewed:packet.someday.reviewed??packet.someday.since}:null);
  const list=JSON.parse(await vault.read(somedayListPath));
  assert.equal(list.entries.some(e=>e.kind==='item'&&e.item_key===packet.item_key),packet.someday!==null);
  assert.ok(Date.parse(list.generated_at)>=Date.parse(record.created_at));
 }else if(packet.operation==='someday-review'){
  // 見直しの記録が残り、「いつかやる」の一覧が記録の後に書き直される（アプリは書いた日時で反映を確かめる）。
  assert.deepEqual({target:ack.result.target,targetId:ack.result.targetId,action:ack.result.action,deduped:ack.result.deduped},{target:packet.target,targetId:packet.target_id,action:packet.action,deduped:false});
  const record=(await readSomedayReviews(vault)).records.find(r=>r.id===ack.result.reviewId);
  assert.deepEqual({target:record.target,id:record.target_id,action:record.action,on:record.on,resume:record.resume_on,event:record.source_event_id},{target:packet.target,id:packet.target_id,action:packet.action,on:packet.on,resume:packet.resume_on,event:packet.request_id});
  const list=JSON.parse(await vault.read(somedayListPath)),listed=list.entries.some(e=>e.kind===packet.target&&(e.idea_id??e.project_id)===packet.target_id);
  assert.equal(listed,['add','keep'].includes(packet.action));
  // 次に再開を考える日は、休止中のプロジェクトの行に載る（nullなら外れる）。
  if(packet.resume_on!==undefined)assert.equal(list.entries.find(e=>e.project_id===packet.target_id).resume_on??null,packet.resume_on);
  // 始めた・やめたアイデアは、しまったアイデアとして一覧に載る。戻すと外れる。
  if(packet.target==='idea')assert.deepEqual((list.closed_ideas??[]).filter(e=>e.idea_id===packet.target_id),['start','drop'].includes(packet.action)?[{idea_id:packet.target_id,action:packet.action,on:packet.on}]:[]);
  assert.ok(Date.parse(list.generated_at)>=Date.parse(record.created_at));
 }else if(packet.operation==='weekly-review'){
  // 見直した日が記録され、点検の一覧が記録の後に書き直される（アプリは書いた日時で反映を確かめる）。
  assert.deepEqual({on:ack.result.on,deduped:ack.result.deduped},{on:packet.on,deduped:false});
  const record=(await readWeeklyReviews(vault)).records.find(r=>r.id===ack.result.weeklyReviewId);
  assert.deepEqual({on:record.on,source:record.source,event:record.source_event_id},{on:packet.on,source:packet.source,event:packet.request_id});
  const list=JSON.parse(await vault.read(weeklyReviewPath));
  assert.deepEqual(list.last_review,{id:record.id,on:packet.on,created_at:record.created_at});
  assert.ok(Date.parse(list.generated_at)>=Date.parse(record.created_at));
 }else if(packet.operation==='item-occurrence'){
  // 今の回を片付けた記録を残し、項目は欄に残したまま期日を次の回へ進める。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,action:ack.result.action,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,action:packet.action,deduped:false});
  const occurrence=(await readItemOccurrences(vault)).records.find(o=>o.id===ack.result.occurrenceId);
  assert.deepEqual({due:occurrence.due,next:occurrence.next_due,source:occurrence.source},{due:packet.due,next:ack.result.nextDue,source:packet.source});
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.equal(item.resolution,null);assert.equal(item.schedule.due,ack.result.nextDue);assert.ok(ack.result.nextDue>packet.due);
 }else if(packet.operation==='item-round-keep'){
  // 「そのまま」の記録を残し、間隔も繰り返しも変えない（期日も進めない）。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,deduped:false});
  const record=(await readItemRoundKeeps(vault)).records.find(r=>r.id===ack.result.keepId);
  assert.deepEqual({project:record.project_id,item:record.item_key,source:record.source,event:record.source_event_id},{project:packet.project_id,item:packet.item_key,source:packet.source,event:packet.request_id});
  const before=(files.files??files)[`90_system/now-items/${packet.project_id}.json`],was=JSON.parse(before).items.find(i=>i.key===packet.item_key);
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.deepEqual({due:item.schedule.due,repeat:item.schedule.repeat,resolution:item.resolution},{due:was.schedule.due,repeat:was.schedule.repeat,resolution:null});
 }else if(packet.operation==='ask'){
  // 問いは受付で答え待ちとして記録し、答えはcycleと同じ処理で作る（モックのモデル）。
  const before=(await readAskRecords(vault)).records.find(r=>r.id===ack.result.askId);
  assert.deepEqual({status:before.status,question:before.question,project:before.project,event:before.source_event_id},{status:'pending',question:packet.text,project:packet.project??null,event:packet.request_id});
  await answerPending(config,new MockLlm());
  const after=(await readAskRecords(vault)).records.find(r=>r.id===ack.result.askId);
  assert.notEqual(after.status,'pending');
 }else if(packet.operation==='research'){
  // 依頼は受付で調べ待ちとして記録し、下書きはcycleと同じ処理で作る（Webを調べないモックのエージェント）。
  const before=(await readResearchRecords(vault)).records.find(r=>r.id===ack.result.researchId);
  assert.deepEqual({status:before.status,question:before.question,project:before.project,use_records:before.use_records,event:before.source_event_id},{status:'pending',question:packet.text,project:packet.project??null,use_records:packet.records!==false,event:packet.request_id});
  await researchPending(config,new MockResearchAgent(),new MockLlm());
  const after=(await readResearchRecords(vault)).records.find(r=>r.id===ack.result.researchId);
  assert.equal(after.status,'done');
 }else if(packet.operation==='research-cancel'){
  // 調べ待ちの依頼は、調べずに取り消したものとして閉じる。
  assert.deepEqual({researchId:ack.result.researchId,cancelled:ack.result.cancelled,deduped:ack.result.deduped},{researchId:packet.research_id,cancelled:true,deduped:false});
  const after=(await readResearchRecords(vault)).records.find(r=>r.id===packet.research_id);
  assert.deepEqual({status:after.status,error:after.error},{status:'failed',error:'cancelled'});
 }else if(packet.operation==='client-preferences'){
  // 送ったまとまりを、送った日時・端末・受付IDとともに記録する。
  const body=JSON.parse(packet.text),stored=await readClientPreferences(vault);
  assert.deepEqual([...ack.result.applied].sort(),Object.keys(body.groups).sort());
  for(const[g,v]of Object.entries(body.groups))assert.deepEqual({device:stored.groups[g].device,request:stored.groups[g].request_id,value:stored.groups[g].value},{device:body.device,request:packet.request_id,value:v.value});
 }else if(packet.operation==='item-hint-dismiss'){
  // 見送りは候補の表示だけを変え、項目は未解決のまま残す。
  assert.deepEqual({projectId:ack.result.projectId,itemKey:ack.result.itemKey,hintInputId:ack.result.hintInputId,deduped:ack.result.deduped},{projectId:packet.project_id,itemKey:packet.item_key,hintInputId:packet.input_id,deduped:false});
  assert.ok((await readHintDismissals(vault)).some(d=>d.id===ack.result.dismissalId&&d.item_key===packet.item_key&&d.input_id===packet.input_id));
  const item=(await readNowItems(vault,packet.project_id)).items.find(i=>i.key===packet.item_key);
  assert.equal(item.resolution,null);assert.equal(item.hints,undefined);assert.ok(!item.related?.some(r=>r.input_id===packet.input_id));
 }else if(packet.operation==='reference-mark'){
  // 資料の記録は、本人の判断（加える・名前・外す）をそのまま残し、資料棚の一覧に反映される。
  assert.deepEqual({inputId:ack.result.inputId,action:ack.result.action,deduped:ack.result.deduped},{inputId:packet.input_id,action:packet.action,deduped:false});
  const record=(await readReferenceMarks(vault)).records.find(r=>r.id===ack.result.markId);
  assert.deepEqual({input:record.input_id,action:record.action,title:record.title,source:record.source,event:record.source_event_id,decided:record.decided_at},{input:packet.input_id,action:packet.action,title:packet.title??null,source:packet.source,event:packet.request_id,decided:new Date(packet.occurred_at).toISOString()});
  await rebuildReferences(config);
  const index=await readReferenceIndex(vault),entry=index.entries.find(e=>e.input_id===packet.input_id);
  if(packet.action==='add')assert.deepEqual({title:entry?.title,by:entry?.added_by,mark:entry?.mark_id,removed:index.removed.some(e=>e.input_id===packet.input_id)},{title:packet.title??null,by:'person',mark:record.id,removed:false});
  else{assert.equal(entry,undefined);assert.equal(index.removed.find(e=>e.input_id===packet.input_id)?.mark_id,record.id);}
  assert.equal(index.marks_through,record.created_at);
 }else if(packet.operation==='git-draft-dismiss'){
  assert.deepEqual({draftId:ack.result.draftId,dismissed:ack.result.dismissed},{draftId:packet.draft_id,dismissed:true});
  assert.equal((await readGitDrafts(config)).find(d=>d.id===packet.draft_id).status,'dismissed');
 }else if(packet.kind==='action'){
  // 本人が追加した行動は、モデルで整理せずに本人の言葉のままNOWの次の一手へ載る。元の行（AIの読み取り）は欄から外れる。
  // 未解決に足した問い（meta.action_section: open）は、次の一手でなく未解決へ載る。
  const saved=(await readInputs(config)).find(i=>i.id===ack.result.inputId),question=packet.meta?.action_section==='open';
  assert.deepEqual({kind:saved.kind,text:saved.text,project:saved.project,tool:saved.tool,meta:saved.meta},{kind:'action',text:packet.text,project:packet.project,tool:undefined,meta:packet.meta});
  // プロジェクトを指定しない行動は、プロジェクト未定の項目一覧（_unassigned）に載る。
  const scope=packet.project??'_unassigned',items=(await readNowItems(vault,scope)).items,item=items.find(i=>i.input_id===saved.id);
  assert.deepEqual({section:item.section,label:item.label,text:item.text,resolution:packet.done?null:item.resolution},question?{section:'open',label:'本人が追加した問い: ',text:packet.text,resolution:null}:{section:'next',label:'本人が追加: ',text:packet.text,resolution:null});
  // もう済んでいた「提案」の行（done）は、引き取ると同時に、同じ受付で完了になる。
  if(packet.done)assert.ok(item.resolution?.id&&item.resolution.action!=='exclude');
  assert.deepEqual(item.action,packet.meta?.action_from_input?{from:{input_id:packet.meta.action_from_input,text:packet.meta.action_from_text,...(packet.meta.action_from_key?{key:packet.meta.action_from_key}:{})}}:{});
  if(packet.meta?.action_from_key)assert.ok(!items.some(i=>i.key===packet.meta.action_from_key));
  // 追加と一緒に付けた手間の目安と札は、行動の記録として項目に載る。
  if(packet.effort!==undefined)assert.equal(item.effort,packet.effort);
  if(packet.contexts!==undefined)assert.deepEqual(item.contexts,packet.contexts);
  // 追加と一緒に付けた期日と繰り返しは、行動の日付の記録として、追加と同じ受付で項目に載る（日付の依頼を別に送らない）。
  if(packet.due!==undefined){
   assert.equal(item.schedule?.due,packet.due);
   assert.deepEqual(item.schedule.repeat?{unit:item.schedule.repeat.unit,every:item.schedule.repeat.every,...(item.schedule.weekdays?{weekdays:item.schedule.weekdays}:{})}:null,packet.repeat??null);
   assert.equal((await readItemSchedules(vault)).records.filter(r=>r.input_id===saved.id).length,1);
   assert.equal(item.schedule.firmness??null,packet.firmness??null);
  }
  // 本人が手で直したNOW.mdか。本体はそのNOW.mdを書き直さず（元の行も残る）、移した行動も、そのプロジェクトの項目一覧に残すことがある。
  const handEdited=async id=>{
   const raw=await vault.read(`10_projects/${id}/NOW.md`);if(raw===undefined)return false;
   const auto=raw.split('<!-- ctx:auto:start -->')[1]?.split('<!-- ctx:auto:end -->')[0]??'',expected=/^generated_hash: (.+)$/m.exec(raw)?.[1];
   return expected!==`sha256:${createHash('sha256').update(auto).digest('hex')}`;
  };
  // 本人が追加した行動を移した（元の行が行動の）ときは、元の行動はどの置き場の一覧からも外れる。
  if(packet.meta?.action_from_input)for(const p of ['_unassigned',...(await vault.files('90_system/now-items')).map(f=>basename(f,'.json')).filter(x=>x!=='_unassigned')])if(!await handEdited(p))assert.ok(!((await readNowItems(vault,p))?.items??[]).some(i=>i.action&&i.input_id===packet.meta.action_from_input));
  const llm=new MockLlm();let calls=0;const complete=llm.complete.bind(llm);llm.complete=(...a)=>{calls++;return complete(...a);};
  await organize(config,llm);assert.equal(calls,0);
  if(packet.meta&&packet.project&&!await handEdited(packet.project))assert.ok(!(await vault.read(`10_projects/${packet.project}/NOW.md`)).includes(`${packet.meta.action_from_text} [${packet.meta.action_from_input}](`));
 }else if(packet.about_item!==undefined){
  // 項目についてのメモは、選んだ項目の文を添えて保存され、項目一覧の`notes`に載る。項目の状態は変わらない。
  const scope=packet.project??'_unassigned',saved=(await readInputs(config)).find(i=>i.id===ack.result.inputId);
  assert.deepEqual({text:saved.text,kind:saved.kind,scope:saved.about_item.project_id,key:saved.about_item.item_key},{text:packet.text,kind:'memo',scope,key:packet.about_item});
  const item=(await readNowItems(vault,scope)).items.find(i=>i.key===packet.about_item);
  assert.equal(item.text,saved.about_item.text);assert.equal(item.notes.input_ids[0],saved.id);
 }else if(packet.continues!==undefined){
  // 続きは前のメモにつながり、プロジェクトを選ばなければ前のメモで指定したプロジェクトを引き継ぐ。
  const inputs=await readInputs(config),saved=inputs.find(i=>i.id===ack.result.inputId),parent=inputs.find(i=>i.id===packet.continues);
  assert.ok(parent);
  assert.deepEqual({continues:saved.continues_input_id,text:saved.text,kind:saved.kind},{continues:packet.continues,text:packet.text,kind:packet.kind??'memo'});
  assert.equal(saved.project,packet.project??parent.project);
  await organize(config,new MockLlm());
 }else if(packet.reference!==undefined){
  // 資料として保存したメモは、保存と同時に資料の記録が付き、AIの分類に関係なく資料棚に載る（アイデアにしない）。
  const saved=(await readInputs(config)).find(i=>i.id===ack.result.inputId);
  assert.deepEqual({text:saved.text,kind:saved.kind},{text:packet.text,kind:packet.kind??'memo'});
  const record=(await readReferenceMarks(vault)).records.find(r=>r.input_id===saved.id);
  assert.deepEqual({action:record.action,title:record.title,source:record.source},{action:'add',title:packet.reference_title??null,source:packet.source});
  await organize(config,new MockLlm());
  // モックのモデルはURLのあるメモを資料と読む。ファイルだけのメモは資料と読まないが、資料棚には載る（AIの分類に関係しない）。
  const receipt=(await readReceipts(config)).find(r=>r.input_id===saved.id);
  assert.equal(receipt?.status,'organized');
  if(!packet.attachment)assert.equal(receipt.result?.category,'reference');
  await rebuildReferences(config);
  const entry=(await readReferenceIndex(vault)).entries.find(e=>e.input_id===saved.id);
  assert.deepEqual({title:entry.title,by:entry.added_by},{title:packet.reference_title??null,by:'person'});
  if(packet.attachment){
   // 添えたファイルはVaultの05_filesに複製され、メモの記録と資料棚の一覧にファイルが載る。受け渡し場所の写しは消える。
   assert.deepEqual({name:saved.attachment.name,bytes:saved.attachment.bytes,sha256:saved.attachment.sha256},packet.attachment);
   assert.match(saved.attachment.path,/^05_files\/\d{4}-\d{2}\/[0-9a-f]{24}\//);
   const copied=await readFile(await vault.path(saved.attachment.path));
   assert.equal(createHash('sha256').update(copied).digest('hex'),packet.attachment.sha256);
   await assert.rejects(stat(transport),{code:'ENOENT'});
   assert.deepEqual(entry.file,{path:saved.attachment.path,name:packet.attachment.name,bytes:packet.attachment.bytes});
  }
 }else{
  // 下書きから作った入力は、確認した下書きのhashが一致すれば使用済みになる。
  await organize(config,new MockLlm());
  assert.equal((await readGitDrafts(config)).find(d=>d.id===packet.meta.git_draft).status,'used');
 }
 }
 assert.equal(await vault.read(path),raw);
 await rebuildDashboard(config,{now:new Date('2026-11-02T00:00:00Z')});
 const snapshot={};for(const dir of ['00_inbox','10_projects','20_ideas','30_knowledge','40_people','90_system','Input'])for(const p of await vault.files(dir))snapshot[p]=await vault.read(p);
 for(const p of ['POLICY.md','REVIEW.md']){const v=await vault.read(p);if(v!==undefined)snapshot[p]=v;}
 await writeFile(out,JSON.stringify(snapshot));
 // 読ませないとしたメモは次の整理で読まれず、やめると、失敗していても次の整理で1回読まれる（状態が変わるので、結果を書いた後に確かめる）。
 if(packet.operation==='organize-skip')assert.equal((await organize(config,new MockLlm())).inputIds.includes(packet.input_id),packet.action==='unskip');
 process.stdout.write(`DartのREQ（${packet.operation}）を受理し、反映と重複なしを確認\n`);
}finally{await rm(root,{recursive:true,force:true});}
