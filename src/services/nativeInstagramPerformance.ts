import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
async function rows(db:Db,sql:string,args:any[]=[]){const [r]=await db.query<any[]>(sql,args);return r;}
function count(v:any){if(v==null)return null;const n=Number(v);return Number.isSafeInteger(n)&&n>=0?n:null;}
function text(v:any,max:number){return typeof v==="string"?v.slice(0,max):"";}
export class NativeInstagramPerformance{
 constructor(private pool=getPool){}
 async read(s:Scope,days:number){
  if(![7,30,90].includes(days))throw Error("invalid_period");
  const db=await this.pool().getConnection();try{
   await db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const owner=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'",[s.brandId,s.userId]);if(owner.length!==1)throw Error("scope_required");
   const [tables]=await rows(db,"SELECT to_regclass('instagram_metrics') AS metrics,to_regclass('instagram_posts') AS posts");
   const result:any={days,source:"recorded",metrics_available:!!tables.metrics,posts_available:!!tables.posts,metrics:[],ranking:[],published_count:null};
   if(tables.metrics){
    const m=await rows(db,`SELECT to_char(date,'YYYY-MM-DD') AS day,followers_count,media_count,impressions,reach_count,profile_views,accounts_engaged
     FROM instagram_metrics WHERE brand_id=? AND date BETWEEN (CURRENT_TIMESTAMP AT TIME ZONE 'America/Fortaleza')::date - (?::int-1) AND (CURRENT_TIMESTAMP AT TIME ZONE 'America/Fortaleza')::date ORDER BY date ASC LIMIT 91`,[s.brandId,days]);
    if(m.length>days||new Set(m.map(x=>x.day)).size!==m.length)throw Error("metric_conflict");
    result.metrics=m.map(x=>({day:x.day,followers:count(x.followers_count),media:count(x.media_count),impressions:count(x.impressions),reach:count(x.reach_count),profile_views:count(x.profile_views),accounts_engaged:count(x.accounts_engaged)}));
   }
   if(tables.posts){
    const window="brand_id=? AND status='published' AND published_at IS NOT NULL AND published_at >= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')- (?::int*interval '1 day') AND published_at <= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')";
    const [n]=await rows(db,"SELECT count(*)::int AS n FROM instagram_posts WHERE "+window,[s.brandId,days]);result.published_count=count(n.n);
    const p=await rows(db,`SELECT id,caption,media_type,likes_count,comments_count,saved,reach_count,impressions FROM instagram_posts WHERE ${window}
     ORDER BY CASE WHEN likes_count IS NULL OR comments_count IS NULL THEN NULL ELSE likes_count::bigint+comments_count::bigint END DESC NULLS LAST,id LIMIT 20`,[s.brandId,days]);
    result.ranking=p.map(x=>({id:text(x.id,64),caption:text(x.caption,2200),type:text(x.media_type,30),likes:count(x.likes_count),comments:count(x.comments_count),saved:count(x.saved),reach:count(x.reach_count),impressions:count(x.impressions)}));
   }
   await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
}
