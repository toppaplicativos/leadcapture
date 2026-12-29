// Synthetic fixture only: never load live data. No provider connections.
export async function seedAudience(pg,user='owner',brand='a'){
 await pg.exec(`
 CREATE TABLE whatsapp_instances(id text primary key,created_by text,brand_id text,owner_type text,status text,name text,phone text);
 CREATE TABLE clients(id text primary key,user_id text,brand_id text,is_active boolean,status text,phone text,email text);
 CREATE TABLE customers(id text primary key,owner_user_id text,user_id text,brand_id text,status text,phone text,email text);
 CREATE TABLE subscriber_club_members(id text primary key,brand_id text,status text,cancelled_at timestamp,phone text,email text);
 CREATE TABLE lgpd_optouts(phone_normalized text,email_normalized text);
 CREATE TABLE wa_send_blocks(phone_normalized text,scope text,user_id text,brand_id text,active boolean,expires_at timestamp);
 CREATE TABLE wa_message_consents(phone_normalized text,user_id text,brand_id text,purpose text,revoked_at timestamp);
 `);
 const sender='5511000000000',num=n=>'55110000000'+String(n).padStart(2,'0');
 const inst=async(id,u,b,owner,status,phone)=>pg.query('INSERT INTO whatsapp_instances VALUES($1,$2,$3,$4,$5,$6,$7)',[id,u,b,owner,status,id==='fixture-wa'?'Conta QA':id,phone]);
 await inst('fixture-wa',user,brand,'admin','connected',sender);
 await inst('offline',user,brand,'admin','disconnected',sender);
 await inst('foreign-brand-wa',user,'foreign-brand','admin','connected',sender);
 await inst('foreign-owner-wa','other',brand,'admin','connected',sender);
 await inst('affiliate-wa',user,brand,'affiliate','connected',sender);
 const client=async(id,u,b,phone,email='',active=true,status='contacted')=>pg.query('INSERT INTO clients VALUES($1,$2,$3,$4,$5,$6,$7)',[id,u,b,active,status,phone,email]);
 for(let n=0;n<=10;n++)await client('c'+n,user,brand,num(n),n===10?'old@example.invalid':'');
 await client('duplicate',user,brand,'+55 (11) 00000-0001');
 await client('local-alias',user,brand,num(10).slice(2),'withdrawn@example.invalid');
 await client('foreign','other',brand,num(30));
 await client('other-brand',user,'foreign-brand',num(31));
 await client('old',user,brand,num(32),'',false);
 await client('inactive',user,brand,num(33),'',true,'inactive');
 const proof=async(n,{u=user,b=brand,i='fixture-wa',s=sender,revoked=false}={})=>pg.query(`INSERT INTO native_campaign_marketing_proofs VALUES($1,$2,$3,$4,$5,'whatsapp','marketing','subject_double_opt_in','synthetic-proof-event-v1','notice-v1',now()-interval '2 days',now()-interval '1 day',CASE WHEN $6::boolean THEN now() ELSE NULL END)`,[u,b,i,s,num(n),revoked]);
 for(const n of [0,1,2,3,4,7,9,10])await proof(n);
 await proof(8,{revoked:true});
 await proof(5,{b:'foreign-brand'});
 await proof(6,{s:num(99)});
 await proof(30,{u:'other'});await proof(31,{b:'foreign-brand'});await proof(32);await proof(33);
 await pg.query("INSERT INTO lgpd_optouts VALUES($1,NULL),(NULL,'withdrawn@example.invalid')",[num(9).slice(2)]);
 await pg.query("INSERT INTO wa_send_blocks VALUES($1,'brand',$2,$3,true,NULL),($4,'brand',$2,'foreign-brand',true,NULL),($5,'global',NULL,NULL,true,now()-interval '1 day')",[num(7),user,brand,num(1),num(2)]);
 await pg.query("INSERT INTO wa_message_consents VALUES($1,$2,$3,'marketing',NULL),($6,$2,$3,'order',NULL),($4,$2,$3,'order',now()),($5,$2,$3,'marketing',NULL)",[num(6),user,brand,num(1),num(5),num(6)]);
 await pg.query("INSERT INTO customers VALUES('lead1',$1,$1,$2,'new',$3,NULL),('lead2',$1,$1,$2,'new',$4,NULL),('lead3','other',$1,$2,'new',$5,NULL)",[user,brand,num(1),num(5),num(30)]);
 await pg.query("INSERT INTO subscriber_club_members VALUES('member1',$1,'active',NULL,$2,NULL),('member2',$1,'active',NULL,$3,NULL),('member3',$1,'active',now(),$4,NULL)",[brand,num(1),num(5),num(2)]);
 return {sender,num};
}
