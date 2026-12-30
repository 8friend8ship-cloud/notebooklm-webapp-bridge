// Translate fixed labels only. Leave login, live status, queue, settings and credentials untouched.
import {current,listen} from './taedi-ui.mjs';
const labels=[
  ['header h1','NotebookLM 작업 관제센터','NotebookLM task dashboard'],
  ['#setupPanel h2','브리지 연결 설정','Bridge connection settings'],
  ['#setupPanel p','중앙 기본값이 자동 로드됩니다. 값이 바뀐 경우에만 수정하세요. 비밀키는 입력하지 않습니다.','Default settings load automatically. Edit them only if they change. Do not enter secret keys.'],
  ['#saveBridgeConfig','설정 저장','Save settings'],
  ['#diagnoseBridge','연결 진단','Check connection'],
  ['#connectExtension','확장 연결 확인','Check extension'],
  ['#loadTasks','오늘 작업 불러오기',"Load today's tasks"],
  ['section h2:last-of-type','작업큐','Task queue'],
];
function refresh(){
  for(const [selector,ko,en] of labels)for(const el of document.querySelectorAll(selector)){
    if(!el.childElementCount && (el.textContent===ko || el.textContent===en)){
      el.lang=current(); el.textContent=el.lang==='en'?en:ko;
    }
  }
}
listen(refresh);
refresh();
