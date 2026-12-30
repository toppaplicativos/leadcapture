import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

test('legacy maintenance scripts require environment-only database connection',()=>{
 for(const path of ['create-followup-sequence.js','fix-campaign-prompt.js','followup/run.js','lead-data-analysis.js']){
  const source=readFileSync(new URL(path,import.meta.url),'utf8');
  assert.match(source,/connectionString:\s*process\.env\.DATABASE_URL\b/);
  assert.match(source,/if\s*\(!process\.env\.DATABASE_URL\?\.trim\(\)\)/);
  assert.doesNotMatch(source,/postgres(?:ql)?:\/\/[^\s"'\x60]+/i);
 }
});
