import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { classifyDuplicates } from '../src/services/smartLeadImport/duplicateRules.ts';

const normalize = value => {
  const s = String(value || '').replace(/\D/g, '');
  return s.length===13?s:s.length===11?'55'+s:null;
};
const lead = (index,name,email,phone=null,extra={}) => ({index,name,email,phone,tags:[],warnings:[],...extra});
test('batch across separate image results is reclassified after review; corrected stale email is new', () => {
  const existing=[{id:'db-1',name:'Existing',phone:null,email:'old@example.invalid'}];
  const rows=[
    lead(0,'One','one@example.invalid','+5585999990001'),
    lead(1,'Same in second image','one@example.invalid','85999990001'),
    lead(2,'Corrected','new@example.invalid',null,{duplicateOf:{id:'db-1',name:'Existing'},warnings:['duplicado de "Existing"']}),
    lead(3,'Known','old@example.invalid'),
  ];
  const out=classifyDuplicates(rows,existing,normalize);
  assert.equal(out[0].duplicateOf,null);
  assert.equal(out[1].duplicateOf.id,'batch:0');
  assert.equal(out[2].duplicateOf,null);
  assert.deepEqual(out[2].warnings,[]);
  assert.equal(out[3].duplicateOf.id,'db-1');
});
test('valid phone numbers with same suffix but different area code are not merged',()=>{
  const rows=[lead(0,'A',null,'+5585999990001'),lead(1,'B',null,'+5511999990001')];
  assert.equal(classifyDuplicates(rows,[],normalize)[1].duplicateOf,null);
});
test('scope never falls back to owner-wide contacts and confirm rechecks only the reviewed payload',()=>{
  const dedup=readFileSync(new URL('../src/services/smartLeadImport/dedup.ts',import.meta.url),'utf8');
  assert.match(dedup,/WHERE \$\{owner\} = \? AND brand_id = \?/);
  assert.match(dedup,/\[userId, brandId\]/);
  assert.doesNotMatch(dedup,/WHERE (user_id|owner_id|owner_user_id) = \?[`"']/);
  const route=readFileSync(new URL('../src/routes/leadImport.ts',import.meta.url),'utf8');
  assert.match(route,/matchesExplicitBrand\(requested, req.brandId\)/);
  assert.ok(route.indexOf('leads = await markDuplicates') < route.indexOf('await customersService.create'));
  assert.match(route,/lead.allowDuplicate === true/);
  assert.match(route,/LGPD_OPTED_OUT/);
});
