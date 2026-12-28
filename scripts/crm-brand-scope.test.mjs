import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { matchesExplicitBrand } from '../src/middleware/explicitBrand.ts';

test('exact explicit brand is mandatory, no brand owner-wide fallback', () => {
  assert.equal(matchesExplicitBrand('brand-a', 'brand-a'), true);
  assert.equal(matchesExplicitBrand('  brand-a  ', 'brand-a'), true);
  assert.equal(matchesExplicitBrand('brand-a', 'brand-b'), false);
  assert.equal(matchesExplicitBrand('brand-a', null), false);
  assert.equal(matchesExplicitBrand('brand-a', undefined), false);
  assert.equal(matchesExplicitBrand(undefined, null), true); // original no-header legacy contract
});
test('customer routes and lead stats both use explicit guard before data access', () => {
  const routes = readFileSync(new URL('../src/routes/customers.ts', import.meta.url), 'utf8');
  assert.ok(routes.indexOf('matchesExplicitBrand(requested, req.brandId)') < routes.indexOf('router.get("/filter-options"'));
  const index = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  const stats = index.slice(index.indexOf('app.get("/api/leads/stats"'), index.indexOf('app.post("/api/leads/:id/validate-whatsapp"'));
  assert.ok(stats.includes('matchesExplicitBrand(requestedBrandId, brandId)'));
  assert.ok(stats.indexOf('matchesExplicitBrand') < stats.indexOf('customersService.getLeadStats'));
  const single = index.slice(index.indexOf('app.post("/api/leads/:id/validate-whatsapp"'), index.indexOf('app.post("/api/leads/validate-whatsapp-batch"'));
  const batch = index.slice(index.indexOf('app.post("/api/leads/validate-whatsapp-batch"'), index.indexOf('app.post("/api/leads/validate-whatsapp-all"'));
  assert.ok(single.indexOf('matchesExplicitBrand(requestedBrandId, brandId)') < single.indexOf('customersService.getById'));
  assert.ok(batch.indexOf('matchesExplicitBrand(requestedBrandId, brandId)') < batch.indexOf('customersService.getById'));
});
