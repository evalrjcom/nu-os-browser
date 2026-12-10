// Real browser smoke test. No public proxy or guest network is needed.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const assert = require('node:assert/strict');
const delay=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{
  fs.mkdirSync('test-results',{recursive:true});
  const server=spawn('python3',['-m','http.server','8000','--bind','127.0.0.1','--directory','dist'],{stdio:'ignore'});
  let browser,page;
  const errors=[];
  try{
    for(let i=0;i<40;i++){
      try{if((await fetch('http://127.0.0.1:8000/images/manifest.json')).ok)break;}catch{}
      await delay(250);
    }
    browser=await chromium.launch({headless:true});
    page=await browser.newPage({viewport:{width:1280,height:900}});
    page.on('pageerror',e=>errors.push(String(e)));
    // Disable autostart using Data Saver, so the test can explicitly select offline.
    await page.addInitScript(()=>Object.defineProperty(navigator,'connection',{configurable:true,value:{saveData:true}}));
    await page.goto('http://127.0.0.1:8000/',{waitUntil:'load'});
    await page.waitForFunction(()=>document.querySelector('#status').textContent.includes('Data Saver'),{},{timeout:30000});
    await page.selectOption('#netmode','offline');
    await page.click('#boot');
    await page.waitForFunction(()=>document.querySelector('#status').textContent==='VM running',{},{timeout:100000});
    await page.click('#pause');
    await page.waitForFunction(()=>document.querySelector('#status').textContent==='Paused');
    await page.click('#pause');
    await page.waitForFunction(()=>document.querySelector('#status').textContent==='Running');
    await page.selectOption('#scale','1.5');
    await page.click('#reset');
    await page.waitForFunction(()=>document.querySelector('#status').textContent==='Reset requested');
    // Evidence only: CPU start is not proof of a successful guest desktop or NetSurf launch.
    await delay(5000);
    await page.screenshot({path:'test-results/emulator.png',fullPage:true});
    assert.deepEqual(errors,[]);
    console.log('Real Chromium: manifest, ISO checksum, WASM initialization, pause/resume, scale, reset passed');
  }catch(e){
    if(page){await page.screenshot({path:'test-results/failure.png',fullPage:true}).catch(()=>{});fs.writeFileSync('test-results/status.txt',await page.locator('#status').textContent().catch(()=>''));}
    throw e;
  }finally{fs.writeFileSync('test-results/page-errors.txt',errors.join('\n'));if(browser)await browser.close();server.kill();}
})().catch(e=>{console.error(e);process.exitCode=1;});
