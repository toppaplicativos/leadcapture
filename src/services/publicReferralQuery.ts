// Only allow the same public attribution grammar as Flutter.
// Invalid/duplicate attribution is represented by a blocking marker, not
// silently removed as if it were an ordinary buyer.
const allowed=/^[a-zA-Z0-9_-]{1,80}$/;
export function publicReferralQuery(input:URLSearchParams):URLSearchParams{
 const output=new URLSearchParams();
 if(input.has("ref_invalid"))return new URLSearchParams({ref_invalid:"1"});
 for(const key of ["ref","cupom"]){
  const values=input.getAll(key);
  if(values.length===0)continue;
  if(values.length!==1||!allowed.test(values[0]))return new URLSearchParams({ref_invalid:"1"});
  output.set(key,values[0]);
 }
 return output;
}
export function publicReferralSuffix(input:URLSearchParams):string{
 const query=publicReferralQuery(input).toString();return query?"?"+query:"";
}
