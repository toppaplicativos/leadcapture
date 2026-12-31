import {Failure} from './core.mjs';
// A single explicitly selected provider. Never forward a key to an arbitrary
// URL, follow redirects, or silently spend a second provider quota on failures.
export function placesProvider({kind,key,fetcher=fetch}){
  return async ({query,location,lat,lng,radius,limit})=>{
    if(!key||!['google','rapid'].includes(kind))throw new Failure('provider_unconfigured',503);
    const rapid=kind==='rapid',host='google-map-places-new-v2.p.rapidapi.com';
    const fields=location?'id,displayName,formattedAddress,location':
      'id,displayName,formattedAddress,location,nationalPhoneNumber,internationalPhoneNumber,rating,userRatingCount,types,websiteUri,googleMapsUri,businessStatus';
    const body={textQuery:query,languageCode:'pt-BR',regionCode:'BR',maxResultCount:Math.min(20,limit)};
    if(!location){
      const d=radius/6371000*180/Math.PI,dl=d/Math.max(0.000001,Math.cos(lat*Math.PI/180));
      const wrap=x=>((x+180)%360+360)%360-180;
      body.locationRestriction={rectangle:{low:{latitude:Math.max(-90,lat-d),longitude:dl>=180?-180:wrap(lng-d)},
        high:{latitude:Math.min(90,lat+d),longitude:dl>=180?180:wrap(lng+dl)}}};
    }
    let response;
    try{
      response=await fetcher('https://'+(rapid?host:'places.googleapis.com')+'/v1/places:searchText',{
        method:'POST',redirect:'error',signal:AbortSignal.timeout(12000),
        headers:{'Content-Type':'application/json','X-Goog-FieldMask':fields.split(',').map(f=>'places.'+f).join(','),
          ...(rapid?{'x-rapidapi-key':key,'x-rapidapi-host':host}:{'X-Goog-Api-Key':key})},
        body:JSON.stringify(body)
      });
    }catch{throw new Failure('provider_unavailable',503);}
    if(!response.ok)throw new Failure(response.status===429?'provider_budget':'provider_unavailable',response.status===429?429:503);
    let data;try{data=await response.json();}catch{throw new Failure('provider_unavailable',503);}
    if(data.places===undefined&&Object.keys(data).length===0)return [];
    if(!Array.isArray(data.places)||data.places.length>20)throw new Failure('provider_unavailable',503);
    return data.places;
  };
}
