import {createHash,createHmac,timingSafeEqual} from "crypto";
export const qaStatuses=["sent","delivered","read","failed"] as const;
export const qaStatusScenarios=["valid","silence","wrong_sender","wrong_account","wrong_actor","wrong_message","wrong_correlation","bad_signature"] as const;
export type QaStatus=typeof qaStatuses[number];
export type QaStatusScenario=typeof qaStatusScenarios[number];
export type QaStatusBinding={owner:string;brand:string;run:string;seq:number;attempt:number;actor:number;correlation:string;message_id:string;created_at:string|Date;key:string};
export type QaStatusEnvelope={owner:string;brand:string;run:string;seq:number;attempt:number;portfolio:string;account:string;sender:string;actor:string;correlation:string;message_id:string;event_id:string;status:QaStatus;occurred_at:string};
const digest=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const sign=(key:string,v:QaStatusEnvelope)=>createHmac("sha256",Buffer.from(key,"hex")).update(JSON.stringify(v)).digest("hex");
const same=(a:string,b:string)=>/^[a-f0-9]{64}$/.test(a)&&/^[a-f0-9]{64}$/.test(b)&&timingSafeEqual(Buffer.from(a,"hex"),Buffer.from(b,"hex"));
export function verifyQaStatus(key:string,received:QaStatusEnvelope,signature:string,expected:QaStatusEnvelope){
 if(!same(signature,sign(key,received)))return "signature_invalid";
 if(received.owner!==expected.owner||received.brand!==expected.brand||received.run!==expected.run||received.seq!==expected.seq||received.attempt!==expected.attempt||
    received.portfolio!==expected.portfolio||received.account!==expected.account||received.sender!==expected.sender)return "scope_mismatch";
 if(received.actor!==expected.actor)return "actor_mismatch";
 if(received.message_id!==expected.message_id)return "message_mismatch";
 if(received.correlation!==expected.correlation||received.event_id!==expected.event_id||received.status!==expected.status||received.occurred_at!==expected.occurred_at)return "correlation_mismatch";
 return "matched";
}
// Fake provider generates an independent, deterministic event. Status event
// timestamps are virtual offsets, not real provider timestamps or delivery proof.
export function fakeQaStatus(b:QaStatusBinding,status:QaStatus,scenario:QaStatusScenario){
 if(scenario==="silence")return {outcome:"no_event",event_id:null,occurred_at:null};
 const occurred_at=new Date(new Date(b.created_at).getTime()+({sent:1000,delivered:2000,read:3000,failed:4000}[status])).toISOString();
 const expected:QaStatusEnvelope={owner:b.owner,brand:b.brand,run:b.run,seq:b.seq,attempt:b.attempt,portfolio:"QA-NEGOCIO",account:"sandbox-whatsapp",sender:"QA-REMETENTE",actor:"QA-ATOR-"+b.actor,correlation:b.correlation,message_id:b.message_id,event_id:"qa-evt-"+digest([b.correlation,status,occurred_at]).slice(0,32),status,occurred_at};
 const received={...expected};
 if(scenario==="wrong_sender")received.sender="QA-OUTRO-REMETENTE";
 if(scenario==="wrong_account")received.account="QA-OUTRA-CONTA";
 if(scenario==="wrong_actor")received.actor="QA-ATOR-OUTRO";
 if(scenario==="wrong_message")received.message_id="qa-msg-"+digest([b.message_id,"other"]).slice(0,32);
 if(scenario==="wrong_correlation")received.correlation="qa-"+digest([b.correlation,"other"]).slice(0,32);
 const signature=scenario==="bad_signature"?"0".repeat(64):sign(b.key,received);
 return {outcome:verifyQaStatus(b.key,received,signature,expected),event_id:received.event_id,occurred_at};
}
type Evidence={status:string;outcome:string;occurred_at:string|Date|null};
// Matched evidence is independent of arrival order. Read implies delivery, not
// a fabricated delivery timestamp. Contradictory delivery/read vs failure is
// explicit conflict, excluded from confirmed delivery/read/failure counters.
export function projectQaStatus(accepted:boolean,events:Evidence[]){
 const when=(kind:string)=>{
  const xs=events.filter(e=>e.outcome==="matched"&&e.status===kind&&e.occurred_at!==null).map(e=>new Date(e.occurred_at!).toISOString()).sort();
  return xs[0]??null;
 };
 const sent_at=when("sent"),delivered_at=when("delivered"),read_at=when("read"),failed_at=when("failed");
 const conflict=!!failed_at&&!!(delivered_at||read_at);
 return {status:conflict?"conflict":read_at?"read":delivered_at?"delivered":failed_at?"failed":sent_at?"sent":accepted?"accepted":"uncertain",
  sent_at,delivered_at,read_at,failed_at,delivery_implied:!conflict&&!!read_at&&!delivered_at,conflict,
  delivered:!conflict&&!!(delivered_at||read_at),read:!conflict&&!!read_at,failed:!conflict&&!!failed_at};
}
