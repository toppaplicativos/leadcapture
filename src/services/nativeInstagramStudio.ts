import {getPool} from "../config/database";
export type InstagramStudioScope={userId:string;brandId:string};
type Db={query<T=any>(sql:string,args?:any[]):Promise<[T,any]>};
const rows=async(db:Db,sql:string,args:any[]=[]) => (await db.query<any[]>(sql,args))[0];
const count=(v:any)=>typeof v==="number"&&Number.isSafeInteger(v)&&v>=0?v:null;
const text=(v:any,max:number)=>typeof v==="string"?v.slice(0,max):"";
const date=(v:any)=>v!=null&&Number.isFinite(new Date(v).getTime())?new Date(v).toISOString():null;
export class NativeInstagramStudio {
 constructor(private pool=getPool){}
 async summary(scope:InstagramStudioScope){
  const db=await this.pool().getConnection();
  try{
   await db.query("BEGIN READ ONLY");
   const owner=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'",[scope.brandId,scope.userId]);
   if(owner.length!==1)throw Error("studio_scope_required");
   const [tables]=await rows(db,"SELECT to_regclass('instagram_connections') AS connections,to_regclass('instagram_posts') AS posts,to_regclass('instagram_metrics') AS metrics");
   const result:any={connection:"disconnected",handle:"",name:"",followers:null,media:null,reach:null,impressions:null,metric_at:null,posts:[]};
   if(tables.connections){
    const con=await rows(db,"SELECT user_id,username,name,followers_count,media_count,is_active,token_expires_at,CASE WHEN access_token IS NOT NULL AND access_token<>'' THEN TRUE ELSE FALSE END AS token_present FROM instagram_connections WHERE brand_id=?",[scope.brandId]);
    if(con.length>1||con.some(r=>r.user_id!==scope.userId))throw Error("studio_connection_scope_conflict");
    if(con.length===1){const c=con[0];result.connection=c.is_active===true&&c.token_present===true&&(c.token_expires_at==null||Date.parse(String(c.token_expires_at))>Date.now())?"registered":"review";result.handle=text(c.username,30);result.name=text(c.name,200);result.followers=count(c.followers_count);result.media=count(c.media_count);}
   }
   // This is local, recorded information only; no provider request or DDL.
   if(tables.posts){
    const p=await rows(db,"SELECT id,caption,media_type,status,scheduled_at,published_at,likes_count,comments_count FROM instagram_posts WHERE brand_id=? ORDER BY updated_at DESC NULLS LAST,id LIMIT 100",[scope.brandId]);
    result.posts=p.map(r=>({id:text(r.id,64),caption:text(r.caption,2200),type:text(r.media_type,30),status:text(r.status,40),date:date(r.scheduled_at??r.published_at),likes:count(r.likes_count),comments:count(r.comments_count)}));
   }
   if(tables.metrics&&result.connection==="registered"){
    const [m]=await rows(db,"SELECT date,reach_count,impressions FROM instagram_metrics WHERE brand_id=? ORDER BY date DESC LIMIT 1",[scope.brandId]);
    if(m){result.reach=count(m.reach_count);result.impressions=count(m.impressions);result.metric_at=date(m.date);}
   }
   await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>undefined);throw e;}finally{db.release();}
 }
}
