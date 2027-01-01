// A stand-in model for l6-live.sh, on loopback: OpenAI's chat completions, streamed. What it answers
// is named by [[name]] in the last user message that has one; a message after that is "taken".
//   PORT=… LOG=<a file> node model.mjs
import fs from "node:fs"
import http from "node:http"

const PORT=+process.env.PORT, LOG=process.env.LOG
const text=c=>typeof c==="string"?c:Array.isArray(c)?c.map(p=>p.text||"").join("\n"):""
const sh=(command,extra={})=>({tool:"shell",args:{action:"run",command,...extra}})
const S={hello:[{text:"Hello from the stand-in."}],slow:[{wait:6000,text:"Slow answer."}],
 tool:[sh("sleep 8; echo tool-ran"),{text:"The tool ran."}],
 perm:[sh("touch perm.txt && ./odd-thing --now"),{text:"After the question."}],
 write:[{tool:"write_file",args:{path:"made.txt",content:"x\n"}},{text:"Wrote it."}],
 question:[{tool:"ask_user_question",args:{questions:[{question:"Which branch?",options:[{label:"main"},{label:"dev"}]}]}},{text:"Took the answer."}],
 ask:[sh("fx ask 'quick [[hello]]'; fx ask 'quick [[hello]]'; echo; sleep 8"),{text:"Asked twice."}],
 words:[{text:"I can do it two ways. Which one do you want?"}],
 bg:[sh("sleep 25; echo bg-done",{yield_time_ms:500}),{text:"Left it running."}],
 push:[sh("git push origin main"),{text:"After the push."}],
 e400:[{status:400}],e401:[{status:401}],e500:[{status:500}],e429:[{status:429}],cut:[{cut:true}],long:[{drip:40}]}
let n=0; const sleep=ms=>new Promise(r=>setTimeout(r,ms))
http.createServer(async(q,r)=>{let raw="";for await(const c of q)raw+=c
 if(q.method==="GET"){r.writeHead(200,{"content-type":"application/json"});return r.end('{"data":[]}')}
 const b=JSON.parse(raw),m=b.messages||[],id=++n; let act={text:"ok"},name="(no tools)",step=0,last=""
 if((b.tools||[]).length){let i=m.length-1;for(;i>=0;i--)if(m[i].role==="user"&&/\[\[\w+\]\]/.test(text(m[i].content)))break
  const users=m.slice(Math.max(i,0)).filter(x=>x.role==="user"); last=text(users.at(-1)?.content).slice(-200)
  name=i<0?"none":text(m[i].content).match(/\[\[(\w+)\]\]/g).pop().slice(2,-2)
  step=m.slice(Math.max(i,0)).filter(x=>x.role==="tool").length
  const s=S[name]; act=!s?{text:"Nothing scripted."}:users.length>1?{text:"Took the follow-up."}:s[Math.min(step,s.length-1)]}
 fs.appendFileSync(LOG,JSON.stringify({id,at:new Date().toISOString(),name,step,act:act.tool||act.status||(act.cut?"cut":"text"),msgs:m.length,last})+"\n")
 await sleep(act.wait||200)
 if(act.status){r.writeHead(act.status,{"content-type":"application/json"});return r.end(JSON.stringify({error:{message:`stand-in says ${act.status}`,type:"x"}}))}
 r.writeHead(200,{"content-type":"text/event-stream"})
 const ch=(d,f=null,x={})=>r.write(`data: ${JSON.stringify({id:`c${id}`,object:"chat.completion.chunk",model:b.model,choices:[{index:0,delta:d,finish_reason:f}],...x})}\n\n`)
 if(act.cut){ch({role:"assistant",content:"Half an ans"});await sleep(200);return r.destroy()}
 if(act.drip){for(let i=0;i<act.drip;i++){ch({role:"assistant",content:`word${i} `});await sleep(250)}ch({},"stop")}
 else if(act.tool){ch({role:"assistant",tool_calls:[{index:0,id:`call_${id}`,type:"function",function:{name:act.tool,arguments:JSON.stringify(act.args)}}]});ch({},"tool_calls")}
 else{ch({role:"assistant",content:act.text});ch({},"stop")}
 r.write(`data: ${JSON.stringify({id:`c${id}`,object:"chat.completion.chunk",model:b.model,choices:[],usage:{prompt_tokens:900,completion_tokens:20,total_tokens:920}})}\n\n`);r.write("data: [DONE]\n\n");r.end()
}).listen(PORT,"127.0.0.1")
