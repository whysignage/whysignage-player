const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const run=(dir,old)=>{
 const sdk=fs.readFileSync(require('node:path').join(__dirname,'..')+'/lib/core/cache/html5_bundle_server.dart','utf8').split("const String kWhySignageSdkJs = r'''")[1].split("'''")[0]
 for(const mode of ['standalone','parent','native']){
  const events=[],messages=[],w={dispatchEvent:e=>events.push(e.type)}
  w.parent=mode==='parent'?{postMessage:m=>messages.push(m)}:w
  if(mode==='native')w.WhySignageBridge={postMessage:s=>messages.push(JSON.parse(s))}
  const ctx=vm.createContext({window:w,CustomEvent:class{constructor(type){this.type=type}},navigator:{language:'it'}})
  vm.runInContext(sdk,ctx);vm.runInContext(sdk,ctx)
  assert.equal(events.length,mode==='native'&&!old?0:1)
  if(mode==='native'){
    if(!old)assert.equal(w.WhySignage.nativeBridgeReady,false)
    w.WhySignage.events.emit('early',{});assert.equal(messages.length,0)
    vm.runInContext('(function(__WHYSIGNAGE_BRIDGE_CAPABILITY__){'+sdk+'})("test-only");',ctx)
    assert.equal(events.length,old?2:1)
    if(!old)assert.equal(w.WhySignage.nativeBridgeReady,true)
    w.WhySignage.events.emit('late',{});assert.equal(messages.length,1);assert.equal(messages[0].capability,'test-only')
  }
  console.log(dir,mode,'ready events',events.length,'OK')
 }
}
run('SDK',false)
