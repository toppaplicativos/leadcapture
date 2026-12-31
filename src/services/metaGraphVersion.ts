// One server-side version for versioned Graph requests. Instagram token
// exchange endpoints are deliberately unversioned.
const supported=new Set(["v23.0","v24.0","v25.0","v26.0"]);
export function metaGraphVersion(value=process.env.LEADCAPTURE_META_GRAPH_VERSION):string{
 const version=value?.trim()||"v23.0";
 if(!supported.has(version))throw Error("meta_graph_version_unsupported");
 return version;
}
export const instagramGraphRoot=()=>`https://graph.instagram.com/${metaGraphVersion()}`;
export const facebookGraphRoot=()=>`https://graph.facebook.com/${metaGraphVersion()}`;
