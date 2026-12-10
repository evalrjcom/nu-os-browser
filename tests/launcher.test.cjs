// Exercise the actual launcher script without downloading an ISO or connecting a relay.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const vm=require('node:vm');
const {webcrypto}=require('node:crypto');
const script=readFileSync('index.html','utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function harness(){
  const elements=new Map();
  const el=id=>{if(!elements.has(id))elements.set(id,{value:'',files:[],textContent:'',disabled:false,replaceChildren(){}});return elements.get(id);};
  const context=vm.createContext({
    document:{getElementById:el,querySelectorAll:()=>[],createElement:()=>({})},
    window:{addEventListener(){}},navigator:{onLine:true},crypto:webcrypto,
    ArrayBuffer,Uint8Array,Blob,TextDecoder,AbortController,URL,performance,
    setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms===60000?25:ms);t.unref();return t;},clearTimeout,
    fetch:async()=>{throw Error('unexpected network request');}
  });
  vm.runInContext(script,context);
  return {context,el,run:code=>vm.runInContext(code,context)};
}
test('user digest cannot override bundled reference',async()=>{
  const h=harness();h.context.buf=new Uint8Array([1,2,3]).buffer;
  const digest=await h.run('sha(buf)');
  h.context.digest=digest;
  assert.equal(await h.run('inspect(buf,"0".repeat(64),digest)'),false);
  assert.equal(await h.run('inspect(buf,digest,"")'),true);
  assert.equal(await h.run('inspect(buf,digest,"f".repeat(64))'),false);
  await assert.rejects(h.run('inspect(buf,digest,"invalid")'),/Invalid expected digest/);
});
test('legacy floppy-only manifest maps to correct image',()=>{
  const h=harness();
  assert.equal(h.run('bundled({kind:"fda",sha256:"abc"},"fda").file'),'kolibri.img');
  assert.equal(h.run('bundled({kind:"fda",sha256:"abc"},"cdrom")'),null);
  assert.equal(h.run('bundled({kind:"cdrom",sha256:"a",floppy_sha256:"b"},"fda").sha'),'b');
});
test('bounded download rejects oversize and empty response',async()=>{
  const h=harness();
  h.context.fetch=async()=>new Response(new Uint8Array(32));
  await assert.rejects(h.run('fetchBuffer("./test","test",16)'),/byte limit/);
  h.context.fetch=async()=>new Response(new Uint8Array(0));
  await assert.rejects(h.run('fetchBuffer("./test","test",16)'),/empty/);
});
test('validates relay endpoint protocol and credentials',()=>{
  const h=harness();
  for(const url of ['fetch','inbrowser','','wisps://example.org/','wss://example.org/']){
    h.context.url=url;assert.doesNotThrow(()=>h.run('validateRelay(url)'));
  }
  for(const url of ['http://example.org/','wss://user:pass@example.org/','wss://exa mple.org/']){
    h.context.url=url;assert.throws(()=>h.run('validateRelay(url)'));
  }
});
test('boot locks inputs until ready and releases after timeout; late event does not run',async()=>{
  const h=harness();let created,runCount=0;
  h.context.window.V86=class{
    constructor(options){this.options=options;this.listeners=new Map();created=this;}
    add_listener(event,fn){this.listeners.set(event,fn);}
    remove_listener(event,fn){if(this.listeners.get(event)===fn)this.listeners.delete(event);}
    screen_set_scale(){}
    async run(){runCount++;}
    async destroy(){}
  };
  h.el('kind').value='hda';h.el('scale').value='1';
  h.el('media').files=[{size:512,arrayBuffer:async()=>new ArrayBuffer(512)}];
  const boot=h.el('boot').onclick();
  assert.equal(h.el('media').disabled,true);
  // Keep an event-loop handle alive while the watchdog fires.
  await Promise.all([boot,new Promise(r=>setTimeout(r,50))]);
  assert.equal(h.el('media').disabled,false);
  assert.match(h.el('status').textContent,/Emulator not ready/);
  created.listeners.get('emulator-ready')?.();
  assert.equal(runCount,0);
  const next=h.el('boot').onclick();
  for(let i=0;i<20&&!created.listeners.has('emulator-ready');i++)await new Promise(r=>setTimeout(r,1));
  created.listeners.get('emulator-ready')?.();
  await next;
  assert.equal(runCount,1);
  assert.equal(h.el('status').textContent,'VM running');
});
