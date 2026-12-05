'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const {mkdtempSync,writeFileSync,readFileSync,rmSync} = require('node:fs');
const {tmpdir} = require('node:os');
const path = require('node:path');
const home = path.resolve(__dirname, '..');
const program = path.join(home, 'bin', 'stationresp.cjs');
const xml = path.join(__dirname, 'reference', 'anmo.xml');
const date = '2010-02-27T06:30:00Z';
const id = 'IU.ANMO.00.BHZ';
function run(args, input) {
  return spawnSync(process.execPath,[program,...args],{encoding:'utf8',input});
}
test('inventory and offline curve work with stdout or stdin',()=>{
  const list=run(['list',xml]);
  assert.equal(list.status,0,list.stderr);
  assert.match(list.stdout,/IU\.ANMO\.00\.BHZ/);
  const result=run(['eval','-','--id',id,'--time',date,'--frequencies','0.01,1','--unit','velocity'],readFileSync(xml,'utf8'));
  assert.equal(result.status,0,result.stderr);
  const lines=result.stdout.trim().split(/\r?\n/);
  assert.equal(lines[0],'frequency_hz,real,imaginary,amplitude,phase_deg');
  assert.equal(lines.length,3);
  const row=lines[2].split(',').map(Number);
  assert.ok(Math.abs(row[3]/3.826185e9-1)<1e-5);
  assert.ok(Math.abs(row[4]+18.36790)<0.001);
});
test('measured spectrum is divided by the corresponding complex response',()=>{
  const options=['--id',id,'--time',date,'--unit','velocity'];
  const curve=run(['eval',xml,...options,'--frequencies','1']);
  assert.equal(curve.status,0,curve.stderr);
  const [f,re,im]=curve.stdout.trim().split(/\r?\n/)[1].split(',').map(Number);
  const data='frequency_hz,real,imaginary\n'+[f,2*re-im,2*im+re].join(',')+'\n';
  const out=run(['correct-spectrum',xml,...options,'--input','-'],data);
  assert.equal(out.status,0,out.stderr);
  const row=out.stdout.trim().split(/\r?\n/)[1].split(',').map(Number);
  assert.ok(Math.abs(row[1]-2)<1e-12 && Math.abs(row[2]-1)<1e-12);
});
test('bad inputs produce an error and leave an existing output alone',()=>{
  const tmp=mkdtempSync(path.join(tmpdir(),'stationresp-cli-'));
  try {
    const out=path.join(tmp,'先前的结果.csv');
    writeFileSync(out,'keep');
    const result=run(['eval',xml,'--id',id,'--time','1900-01-01','--frequencies','1','-o',out]);
    assert.notEqual(result.status,0);
    assert.match(result.stderr,/epoch/i);
    assert.equal(result.stdout,'');
    assert.equal(readFileSync(out,'utf8'),'keep');
    const bad=run(['eval',xml,'--id',id,'--time',date,'--frequencies','0.01,,1']);
    assert.notEqual(bad.status,0);
  } finally {rmSync(tmp,{recursive:true,force:true});}
});
