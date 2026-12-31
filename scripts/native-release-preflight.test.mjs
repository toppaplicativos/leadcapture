import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {fileURLToPath} from 'node:url';import {spawnSync} from 'node:child_process';import vm from 'node:vm';
const root=new URL('../apps/leadcapture_flutter/',import.meta.url),read=p=>readFileSync(new URL(p,root),'utf8'),guard=fileURLToPath(new URL('ios/Flutter/check-store-release.sh',root));
const base={CONFIGURATION:'Release',LC_STORE_RELEASE:'YES',LC_IOS_BUNDLE_ID:'com.example.fixtureapp',PRODUCT_BUNDLE_IDENTIFIER:'com.example.fixtureapp',LC_IOS_TEAM_ID:'ABCDE12345',DEVELOPMENT_TEAM:'ABCDE12345',CODE_SIGNING_ALLOWED:'YES',SDK_NAME:'iphoneos26.0',SDK_VERSION:'26.0',XCODE_VERSION_MAJOR:'2600',DART_DEFINES:''};
const enc=s=>Buffer.from(s).toString('base64');
const run=extra=>spawnSync('sh',[guard],{encoding:'utf8',env:{PATH:process.env.PATH,...base,...extra}});
test('iOS store build guard blocks unsigned, placeholders, old SDK and QA pilot; Debug is unaffected',()=>{
 assert.equal(run({CONFIGURATION:'Debug',LC_STORE_RELEASE:'',LC_IOS_BUNDLE_ID:'',CODE_SIGNING_ALLOWED:'NO'}).status,0);
 assert.equal(run({DART_DEFINES:[enc('LEADCAPTURE_API_ORIGIN=https://app.leadcapture.online'),enc('RADAR_PILOT_LOGIN=false')].join(',')}).status,0);
 for(const extra of [{LC_STORE_RELEASE:''},{LC_IOS_BUNDLE_ID:''},{LC_IOS_BUNDLE_ID:'online.leadcapture.leadcaptureFlutter',PRODUCT_BUNDLE_IDENTIFIER:'online.leadcapture.leadcaptureFlutter'},{CODE_SIGNING_ALLOWED:'NO'},{SDK_NAME:'iphonesimulator26.0'},{SDK_VERSION:'25.4'},{XCODE_VERSION_MAJOR:'2500'},{DEVELOPMENT_TEAM:'WRONG12345'},{DART_DEFINES:enc('LEADCAPTURE_API_ORIGIN=http://127.0.0.1:8784')},{DART_DEFINES:enc('LEADCAPTURE_LOCAL_QA=true')},{DART_DEFINES:enc('RADAR_PILOT_LOGIN=true')},{DART_DEFINES:enc('RADAR_PILOT_URL=https://qa.example.invalid')},{DART_DEFINES:[enc('LEADCAPTURE_API_ORIGIN=https://app.leadcapture.online'),enc('LEADCAPTURE_API_ORIGIN=https://app.leadcapture.online')].join(',')},{DART_DEFINES:'invalid!'}]){
  const r=run(extra);assert.notEqual(r.status,0,JSON.stringify(extra));assert.ok(r.stderr.includes('LeadCapture release:'),r.stderr);
 }
 const xcode=read('ios/Runner.xcodeproj/project.pbxproj');assert.match(xcode,/check-store-release\.sh/);assert.match(xcode,/PRODUCT_BUNDLE_IDENTIFIER = "\$\(LC_IOS_BUNDLE_ID\)"/);assert.match(xcode,/DEVELOPMENT_TEAM = "\$\(LC_IOS_TEAM_ID\)"/);
});
test('Android release configuration never falls back to debug signing and device data is excluded from backup',()=>{
 const gradle=read('android/app/build.gradle.kts'),manifest=read('android/app/src/main/AndroidManifest.xml'),debug=read('android/app/src/debug/AndroidManifest.xml'),backup=read('android/app/src/main/res/xml/lead_backup_rules.xml');
 assert.match(gradle,/signingConfig = signingConfigs\.findByName\("storeRelease"\)/);assert.doesNotMatch(gradle,/signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)/);
 assert.match(gradle,/name == "preReleaseBuild"/);assert.match(gradle,/releaseChannel == "YES"/);assert.match(gradle,/applicationIdSuffix = "\.debug"/);assert.match(gradle,/targetSdk = maxOf\(36, flutter.targetSdkVersion\)/);assert.match(gradle,/LEADCAPTURE_LOCAL_QA/);assert.match(gradle,/RADAR_PILOT_LOGIN/);assert.match(gradle,/RADAR_PILOT_URL/);assert.match(gradle,/androiddebugkey/);
 assert.match(manifest,/android:allowBackup="false"/);assert.match(manifest,/android:dataExtractionRules="@xml\/lead_backup_rules"/);assert.match(manifest,/android:usesCleartextTraffic="false"/);assert.match(debug,/android:usesCleartextTraffic="true"/);
 for(const section of ['cloud-backup','device-transfer']){const contents=backup.match(new RegExp('<'+section+'[^>]*>([\\s\\S]+?)</'+section+'>'))?.[1];assert.ok(contents);for(const domain of ['root','file','database','sharedpref','external','device_root','device_file','device_database','device_sharedpref'])assert.ok(contents.includes('domain="'+domain+'"'),section+': '+domain);}
 assert.doesNotMatch(manifest,/READ_CONTACTS|ACCESS_FINE_LOCATION|READ_SMS|RECORD_AUDIO|POST_NOTIFICATIONS/);
});
test('existing brand launch resource, iOS permissions and desktop file chooser sandbox',()=>{
 const vector=read('android/app/src/main/res/drawable/launch_brand.xml');assert.match(vector,/android:viewportWidth="32"/);assert.match(vector,/android:strokeColor="#FFFFFF"/);
 for(const path of ['drawable','drawable-v21'])assert.match(read('android/app/src/main/res/'+path+'/launch_background.xml'),/@drawable\/launch_brand/);
 for(const path of ['values-v31','values-night-v31'])assert.match(read('android/app/src/main/res/'+path+'/styles.xml'),/windowSplashScreenAnimatedIcon/);
 const launch=read('ios/Runner/Base.lproj/LaunchScreen.storyboard');assert.match(launch,/image="LaunchImage"/);assert.match(launch,/width="108" height="108"/);
 for(const [suffix,size] of [['',108],['@2x',216],['@3x',324]]){const b=readFileSync(new URL('ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage'+suffix+'.png',root));assert.equal(b.readUInt32BE(16),size);assert.equal(b.readUInt32BE(20),size);}
 const plist=read('ios/Runner/Info.plist');assert.match(plist,/NSCameraUsageDescription/);assert.match(plist,/NSPhotoLibraryUsageDescription/);assert.doesNotMatch(plist,/NSAllowsArbitraryLoads/);
 for(const p of ['DebugProfile','Release']){const ent=read('macos/Runner/'+p+'.entitlements');assert.match(ent,/com.apple.security.network.client/);assert.match(ent,/com.apple.security.files.user-selected.read-write/);assert.match(ent,/keychain-access-groups/);}
 assert.doesNotMatch(read('macos/Runner/Release.entitlements'),/network.server|allow-jit/);
});
function browserFixture({slug=null,manifest='https://preview.example.invalid/manifest.json',installed=false,secure=true,ios=false}={}){
 const handlers={};const link={href:manifest};const marker=slug===null?null:{content:slug};
 const navigator={standalone:false,userAgent:ios?'iPhone':'Chromium',platform:ios?'iPhone':'Linux',maxTouchPoints:0,onLine:true};
 const window={navigator,location:{origin:'https://preview.example.invalid'},isSecureContext:secure,matchMedia:()=>({matches:installed}),addEventListener:(n,h)=>handlers[n]=h};
 const document={baseURI:'https://preview.example.invalid/',querySelector:q=>q==='meta[name="lc-pwa-store"]'?marker:q==='link[rel="manifest"]'?link:q==='link[rel="manifest"][href="/pwa-native/store/'+slug+'/manifest.webmanifest"]'&&manifest.endsWith('/pwa-native/store/'+slug+'/manifest.webmanifest')?link:null,getElementById:()=>null};
 vm.runInNewContext(read('web/lc-install.js'),{window,document,navigator,URL});return {window,handlers,navigator};
}
test('main app install prompt is explicit, store prompt stays separate, iOS and offline guidance',async()=>{
 const a=browserFixture();assert.equal(a.window.leadCaptureAppInstallState(),'manual');assert.equal(a.window.leadCaptureInstallState('aurora'),'hidden');
 let prevented=0,prompts=0;a.handlers.beforeinstallprompt({preventDefault:()=>prevented++,prompt:async()=>prompts++,userChoice:Promise.resolve({outcome:'accepted'})});
 assert.equal(prevented,1);assert.equal(prompts,0);assert.equal(a.window.leadCaptureAppInstallState(),'prompt');a.navigator.onLine=false;assert.equal(await a.window.leadCaptureAppInstallPrompt(),'unavailable');assert.equal(prompts,0);a.navigator.onLine=true;assert.equal(await a.window.leadCaptureAppInstallPrompt(),'accepted');assert.equal(prompts,1);assert.equal(await a.window.leadCaptureAppInstallPrompt(),'unavailable');a.handlers.appinstalled();assert.equal(a.window.leadCaptureAppInstallState(),'installed');
 const s=browserFixture({slug:'aurora',manifest:'https://preview.example.invalid/pwa-native/store/aurora/manifest.webmanifest'});assert.equal(s.window.leadCaptureAppInstallState(),'hidden');assert.equal(s.window.leadCaptureInstallState('aurora'),'manual');s.handlers.beforeinstallprompt({preventDefault(){},prompt:async()=>prompts++,userChoice:Promise.resolve({outcome:'dismissed'})});assert.equal(await s.window.leadCaptureAppInstallPrompt(),'unavailable');assert.equal(await s.window.leadCaptureInstallPrompt('brisa'),'unavailable');assert.equal(await s.window.leadCaptureInstallPrompt('aurora'),'dismissed');assert.equal(prompts,2);
 assert.equal(browserFixture({ios:true}).window.leadCaptureAppInstallState(),'ios');assert.equal(browserFixture({installed:true}).window.leadCaptureAppInstallState(),'installed');assert.equal(browserFixture({secure:false}).window.leadCaptureAppInstallState(),'hidden');assert.equal(browserFixture({slug:'invalid!',manifest:'https://preview.example.invalid/manifest.json'}).window.leadCaptureAppInstallState(),'hidden');assert.equal(browserFixture({manifest:'https://other.example.invalid/manifest.json'}).window.leadCaptureAppInstallState(),'hidden');
});
