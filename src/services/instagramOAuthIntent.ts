import {createHash,randomBytes,randomUUID} from "crypto";
type Db={query<T=any>(sql:string,args?:any[]):Promise<[T,any]>};
type Pool={getConnection():Promise<Db&{release():void}>};
const rows=async(db:Db,sql:string,args:any[]=[]) => (await db.query<any[]>(sql,args))[0];
export class InstagramOAuthError extends Error {constructor(public code:string){super(code);}}
const fail=(code:string):never=>{throw new InstagramOAuthError(code);};
const sha=(v:string)=>createHash("sha256").update(v).digest("hex");
const nonce=(v:unknown):v is string=>typeof v==="string"&&/^[0-9a-f]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
type Scope={userId:string;brandId:string;appId:string;redirectUri:string};
type Claimed=Scope&{stateHash:string;browserHash:string};
export type VerifiedInstagramProfile={accountId:string;username:string;name:string;picture:string;followers:number;follows:number;media:number;biography:string;website:string;accessToken:string;expiresIn:number};
function validateScope(s:Scope){
 if(!id(s.userId)||!id(s.brandId)||!/^\d{5,32}$/.test(s.appId))fail("oauth_scope_invalid");
 try{const u=new URL(s.redirectUri);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/api/meta/oauth/callback")fail("oauth_config_invalid");}catch{fail("oauth_config_invalid");}
}
async function transaction<T>(pool:Pool,action:(db:Db)=>Promise<T>):Promise<T>{
 const db=await pool.getConnection();try{await db.query("BEGIN");const result=await action(db);await db.query("COMMIT");return result;}
 catch(e){await db.query("ROLLBACK").catch(()=>undefined);throw e;}finally{db.release();}
}
async function lockOwner(db:Db,s:Scope){
 const [brand]=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active' FOR UPDATE",[s.brandId,s.userId]);
 const [user]=await rows(db,"SELECT id FROM users WHERE id=? AND is_active=TRUE FOR SHARE",[s.userId]);
 const [pilot]=await rows(db,"SELECT enabled FROM instagram_oauth_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[s.userId,s.brandId]);
 if(!brand||!user||pilot?.enabled!==true)fail("oauth_scope_unavailable");
}
export class InstagramOAuthIntentStore{
 constructor(private pool:Pool){}
 async issue(s:Scope){
  validateScope(s);
  const state=randomBytes(32).toString("hex"),browser=randomBytes(32).toString("hex");
  await transaction(this.pool,async db=>{
   await lockOwner(db,s);
   await db.query("UPDATE instagram_oauth_intents SET status='superseded' WHERE user_id=? AND brand_id=? AND status IN ('pending','claimed')",[s.userId,s.brandId]);
   await db.query("DELETE FROM instagram_oauth_intents WHERE user_id=? AND brand_id=? AND expires_at<clock_timestamp()-interval '1 day'",[s.userId,s.brandId]);
   await db.query("INSERT INTO instagram_oauth_intents(state_hash,browser_hash,user_id,brand_id,app_id,redirect_uri,status,expires_at) VALUES (?,?,?,?,?,?,'pending',clock_timestamp()+interval '10 minutes')",[sha(state),sha(browser),s.userId,s.brandId,s.appId,s.redirectUri]);
  });
  return {state,browser};
 }

 async issueLaunch(s:Scope){
  validateScope(s);const ticket=randomBytes(32).toString("hex");
  await transaction(this.pool,async db=>{
   await lockOwner(db,s);
   await db.query("UPDATE instagram_oauth_browser_launches SET status='superseded' WHERE user_id=? AND brand_id=? AND status='pending'",[s.userId,s.brandId]);
   await db.query("DELETE FROM instagram_oauth_browser_launches WHERE user_id=? AND brand_id=? AND expires_at<clock_timestamp()-interval '1 day'",[s.userId,s.brandId]);
   await db.query("INSERT INTO instagram_oauth_browser_launches(ticket_hash,user_id,brand_id,app_id,redirect_uri,status,expires_at) VALUES(?,?,?,?,?,'pending',clock_timestamp()+interval '2 minutes')",[sha(ticket),s.userId,s.brandId,s.appId,s.redirectUri]);
  });return ticket;
 }
 async consumeLaunch(ticket:unknown,appId:string,redirectUri:string){
  if(!nonce(ticket))fail("oauth_session_invalid");
  const state=randomBytes(32).toString("hex"),browser=randomBytes(32).toString("hex"),ticketHash=sha(ticket);
  await transaction(this.pool,async db=>{
   const [hint]=await rows(db,"SELECT user_id,brand_id,app_id,redirect_uri FROM instagram_oauth_browser_launches WHERE ticket_hash=?",[ticketHash]);
   if(!hint||hint.app_id!==appId||hint.redirect_uri!==redirectUri)fail("oauth_session_invalid");
   const s:Scope={userId:hint.user_id,brandId:hint.brand_id,appId,redirectUri};
   await lockOwner(db,s);
   const [,changed]=await db.query("UPDATE instagram_oauth_browser_launches SET status='consumed' WHERE ticket_hash=? AND user_id=? AND brand_id=? AND app_id=? AND redirect_uri=? AND status='pending' AND expires_at>clock_timestamp()",[ticketHash,s.userId,s.brandId,appId,redirectUri]);
   if(changed.affectedRows!==1)fail("oauth_session_invalid");
   await db.query("UPDATE instagram_oauth_intents SET status='superseded' WHERE user_id=? AND brand_id=? AND status IN ('pending','claimed')",[s.userId,s.brandId]);
   await db.query("INSERT INTO instagram_oauth_intents(state_hash,browser_hash,user_id,brand_id,app_id,redirect_uri,status,expires_at) VALUES (?,?,?,?,?,?,'pending',clock_timestamp()+interval '10 minutes')",[sha(state),sha(browser),s.userId,s.brandId,appId,redirectUri]);
  });return {state,browser};
 }
 async claim(state:unknown,browser:unknown,appId:string,redirectUri:string):Promise<Claimed>{
  if(!nonce(state)||!nonce(browser))fail("oauth_session_invalid");
  const stateHash=sha(state),browserHash=sha(browser);
  return transaction(this.pool,async db=>{
   // Read immutable identity first; lock the brand before the intent to
   // serialize start/claim/finish across independent instances.
   const [hint]=await rows(db,"SELECT user_id,brand_id,app_id,redirect_uri,browser_hash FROM instagram_oauth_intents WHERE state_hash=?",[stateHash]);
   if(!hint||hint.browser_hash!==browserHash||hint.app_id!==appId||hint.redirect_uri!==redirectUri)fail("oauth_session_invalid");
   const s:Claimed={userId:hint.user_id,brandId:hint.brand_id,appId,redirectUri,stateHash,browserHash};
   await lockOwner(db,s);
   const [,changed]=await db.query("UPDATE instagram_oauth_intents SET status='claimed' WHERE state_hash=? AND browser_hash=? AND user_id=? AND brand_id=? AND app_id=? AND redirect_uri=? AND status='pending' AND expires_at>clock_timestamp()",[stateHash,browserHash,s.userId,s.brandId,appId,redirectUri]);
   if(changed.affectedRows!==1)fail("oauth_session_invalid");
   return s;
  });
 }
 async fail(claimed:Claimed){
  await transaction(this.pool,async db=>{await db.query("UPDATE instagram_oauth_intents SET status='failed' WHERE state_hash=? AND browser_hash=? AND user_id=? AND brand_id=? AND status='claimed'",[claimed.stateHash,claimed.browserHash,claimed.userId,claimed.brandId]);});
 }
 async complete(s:Claimed,profile:VerifiedInstagramProfile,appSecret:string){
  if(!/^\d{5,32}$/.test(profile.accountId)||!profile.username||!profile.accessToken||!Number.isSafeInteger(profile.expiresIn)||profile.expiresIn<60||profile.expiresIn>60*60*24*90)fail("oauth_profile_invalid");
  return transaction(this.pool,async db=>{
   await lockOwner(db,s);
   const [intent]=await rows(db,"SELECT status,expires_at>clock_timestamp() AS live FROM instagram_oauth_intents WHERE state_hash=? AND browser_hash=? AND user_id=? AND brand_id=? AND app_id=? AND redirect_uri=? FOR UPDATE",[s.stateHash,s.browserHash,s.userId,s.brandId,s.appId,s.redirectUri]);
   if(intent?.status!=="claimed"||intent.live!==true)fail("oauth_session_invalid");
   // One account per brand, and one brand per IG professional ID for
   // OAuth connections. Other legacy writers need the same constraint
   // before production enrollment (see parity gate).
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",["instagram-account",profile.accountId]);
   const linked=await rows(db,"SELECT id,user_id,brand_id,account_id,ig_user_id FROM instagram_connections WHERE brand_id=? OR account_id=? OR ig_user_id=? FOR UPDATE",[s.brandId,profile.accountId,profile.accountId]);
   if(linked.length>1||linked.some(x=>x.brand_id!==s.brandId||x.user_id!==s.userId||String(x.account_id||"")!==profile.accountId||x.ig_user_id&&String(x.ig_user_id)!==profile.accountId))fail("oauth_account_conflict");
   const values=[profile.accessToken,profile.accountId,s.appId,appSecret,profile.accountId,profile.username,profile.name,profile.picture,profile.followers,profile.follows,profile.media,profile.biography,profile.website,profile.expiresIn];
   if(linked.length===1){
    await db.query(`UPDATE instagram_connections SET access_token=?,account_id=?,app_id=?,app_secret=?,ig_user_id=?,username=?,name=?,profile_picture_url=?,followers_count=?,follows_count=?,media_count=?,biography=?,website=?,token_expires_at=clock_timestamp()+ (? * interval '1 second'),is_active=TRUE,updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=?`,[...values,linked[0].id,s.userId,s.brandId]);
   }else{
    await db.query(`INSERT INTO instagram_connections(id,brand_id,user_id,access_token,account_id,app_id,app_secret,ig_user_id,username,name,profile_picture_url,followers_count,follows_count,media_count,biography,website,token_expires_at,is_active) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,clock_timestamp()+ (? * interval '1 second'),TRUE)`,[randomUUID(),s.brandId,s.userId,...values]);
   }
   await db.query("UPDATE instagram_oauth_intents SET status='completed' WHERE state_hash=? AND status='claimed'",[s.stateHash]);
  });
 }
}
