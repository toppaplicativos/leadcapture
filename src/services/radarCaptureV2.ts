import { canonicalRadarHash, validRadarId, RadarOperationError, RadarScope, RadarOperation, ClaimInput } from "./radarOperations";

export type RadarCaptureInput = {
  claim: ClaimInput; validate: boolean; places: any[]; draftTemplate: string | null;
  context: { query: string; location: string; radius: number };
};
export function parseRadarCapture(body: any): RadarCaptureInput {
  if (!validRadarId(body?.operationId) || body?.mode !== "crm_only" ||
      typeof body?.validateWhatsApp !== "boolean" || !Array.isArray(body?.leads) ||
      body.leads.length < 1 || body.leads.length > 40 ||
      body.executeAutomation === true || body.distribute === true || body.autoFeed === true) {
    throw new RadarOperationError("invalid_capture_contract", 400);
  }
  const text = (value: any, limit: number) => typeof value === "string" ? value.trim().slice(0, limit) : "";
  const context = { query: text(body.query,120), location: text(body.location,200), radius: Number(body.radius) };
  if (context.query.length < 2 || !context.location || !Number.isFinite(context.radius) || context.radius < 100 || context.radius > 50000)
    throw new RadarOperationError("invalid_capture_context", 400);
  const places = body.leads.map((p: any) => {
    const id = text(p?.placeId ?? p?.id,200), name = text(p?.name,300);
    const latitude = p?.location?.latitude, longitude = p?.location?.longitude;
    if (!id || !name || typeof latitude !== "number" || typeof longitude !== "number" ||
        !Number.isFinite(latitude) || !Number.isFinite(longitude) || Math.abs(latitude)>90 || Math.abs(longitude)>180)
      throw new RadarOperationError("invalid_capture_place",400);
    return {
      id, displayName:{text:name}, formattedAddress:text(p.address,500),
      internationalPhoneNumber:text(p.phone,60), nationalPhoneNumber:text(p.phone,60),
      rating:typeof p.rating==="number" && Number.isFinite(p.rating) ? p.rating : undefined,
      userRatingCount:typeof p.reviews==="number" && Number.isFinite(p.reviews) ? p.reviews : undefined,
      types:[text(p.category,100)].filter(Boolean), websiteUri:text(p.website,500),
      googleMapsUri:text(p.googleMapsUri,500), businessStatus:text(p.businessStatus,100),
      location:{latitude,longitude}
    };
  });
  const placeIds=places.map((p:any)=>p.id);
  if(new Set(placeIds).size!==placeIds.length) throw new RadarOperationError("invalid_capture_selection",400);
  const auto = body.auto == null ? null : body.auto;
  if (auto !== null && (typeof auto !== "object" || Array.isArray(auto) || !validRadarId(auto.runId) || ![10,25,50].includes(auto.limit) || placeIds.length>auto.limit))
    throw new RadarOperationError("invalid_auto_policy",400);
  const policy=auto ? {runId:auto.runId,limit:auto.limit} : null;
  const validate=body.validateWhatsApp;
  const draftTemplate=body.draftTemplate==null?null:typeof body.draftTemplate==="string"?body.draftTemplate.trim():"";
  if(draftTemplate!==null&&(draftTemplate.length<5||draftTemplate.length>300))
    throw new RadarOperationError("invalid_draft_template",400);
  return {validate,places,context,draftTemplate,claim:{operationId:body.operationId, placeIds, auto:policy,
    runSignature:policy?canonicalRadarHash({context,validate,draftTemplate}):null,
    fingerprint:canonicalRadarHash({places,context,validate,policy,draftTemplate})}};
}
export type RadarCaptureDeps = {
  get(scope:RadarScope,id:string):Promise<RadarOperation|null>;
  claim(scope:RadarScope,input:ClaimInput):Promise<{owned:boolean;operation:RadarOperation}>;
  finish(scope:RadarScope,op:RadarOperation,receipt:any,review:boolean):Promise<RadarOperation>;
  authorize(scope:RadarScope,count:number,validate:boolean): Promise<void>;
  persist(scope:RadarScope,places:any[],context:RadarCaptureInput["context"]):Promise<{
    createdLeadIds:string[];createdPlaceIds:string[];existingPlaceIds:string[];
  }>;
  validate(scope:RadarScope,ids:string[]):Promise<number>;
};
export async function performRadarCapture(scope:RadarScope,input:RadarCaptureInput,deps:RadarCaptureDeps):Promise<RadarOperation> {
  const existing=await deps.get(scope,input.claim.operationId);
  if(existing){
    if(existing.status!=="cancelled" && existing.fingerprint!==input.claim.fingerprint)
      throw new RadarOperationError("radar_operation_payload_mismatch");
    return existing; // replay receives receipt/status, no budget or side effects
  }
  await deps.authorize(scope,input.places.length,input.validate);
  const {owned,operation}=await deps.claim(scope,input.claim);
  if(!owned)return operation;
  // The claim is committed before any CRM action. A timeout/crash does not
  // release the reservation, and no worker can repeat it automatically.
  let created=new Set<string>(), known=new Set<string>(), validation=0, validationUncertain=false;
  try{
    // Recheck after acquiring the scope reservation, before CRM mutations.
    await deps.authorize(scope,input.places.length,input.validate);
    const persisted=await deps.persist(scope,input.places,input.context);
    created=new Set(persisted.createdPlaceIds||[]);
    known=new Set(persisted.existingPlaceIds||[]);
    if(input.validate&&persisted.createdLeadIds?.length){
      try{validation=await deps.validate(scope,persisted.createdLeadIds);}
      catch{validationUncertain=true;}
    }
  }catch{
    // CRM may have committed a subset. Keep per-place unknowns for review.
  }
  const results=input.claim.placeIds.map(place_id=>({place_id,status:created.has(place_id)?"created":known.has(place_id)?"existing":"unconfirmed"}));
  const num=(s:string)=>results.filter(r=>r.status===s).length;
  // Prepared copy only, no external action. Only confirmed new contacts
  // get a draft, and the operation receipt retains it for later review.
  const drafts=input.draftTemplate ? input.places.filter(p=>created.has(p.id)).map(p=>({
    place_id:p.id, name:p.displayName.text,
    text:input.draftTemplate!.replace(/\{(empresa|segmento)\}/g,(_,key)=>key==="empresa"?p.displayName.text:input.context.query).slice(0,480)
  })) : [];
  const receipt={success:true,brand_id:scope.brandId,mode:"crm_only",operation_id:operation.operation_id,
    total:results.length,created:num("created"),skipped:num("existing")+num("unconfirmed"),
    results,automation:{enabled:false,queued_jobs:0},distribution_queued:0,
    validation_queued:validation,validation_uncertain:validationUncertain,drafts};
  return deps.finish(scope,operation,receipt,num("unconfirmed")>0||validationUncertain);
}
