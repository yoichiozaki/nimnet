// UI strings: English/Japanese parity and every key used by the page exists.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

import { STRINGS, LANGS, detectLang, t, tr, NODE_STATES, EDGE_STATES, METRICS } from '../js/i18n.js';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const jsDir = new URL('../js/', import.meta.url);
const jsSources = readdirSync(jsDir)
  .filter((f) => f.endsWith('.js'))
  .map((f) => ({ file: f, text: readFileSync(new URL(f, jsDir), 'utf8') }));

const placeholders = (s) => [...String(s).matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

describe('i18n', () => {
  test('English and Japanese tables have the same keys, value types and placeholders', () => {
    assert.deepEqual(LANGS, ['en', 'ja']);
    const en = STRINGS.en;
    const ja = STRINGS.ja;
    assert.deepEqual(Object.keys(ja).sort(), Object.keys(en).sort());
    for (const k of Object.keys(en)) {
      assert.equal(typeof ja[k], typeof en[k], `${k}: same type`);
      if (typeof en[k] === 'string') {
        assert.ok(en[k].length > 0 && ja[k].length > 0, `${k}: non-empty`);
        assert.deepEqual(placeholders(ja[k]), placeholders(en[k]), `${k}: same placeholders`);
      }
    }
  });

  test('every data-i18n / data-i18n-aria / data-i18n-title key in index.html exists', () => {
    const keys = [...html.matchAll(/data-i18n(?:-aria|-title)?="([^"]+)"/g)].map((m) => m[1]);
    assert.ok(keys.length > 50, `found ${keys.length} keys`);
    for (const k of keys) {
      assert.equal(typeof STRINGS.en[k], 'string', `en.${k}`);
      assert.equal(typeof STRINGS.ja[k], 'string', `ja.${k}`);
    }
  });

  test('every literal key passed to t()/T() in the scripts exists', () => {
    let n = 0;
    for (const { file, text } of jsSources) {
      const re = /\b(?:T\(\s*|t\(\s*[\w.]+,\s*)'([A-Za-z0-9_]+)'/g;
      for (const m of text.matchAll(re)) {
        n++;
        assert.ok(m[1] in STRINGS.en, `${file}: unknown UI key '${m[1]}'`);
      }
    }
    assert.ok(n > 30, `checked ${n} call sites`);
  });

  test('legend states and metric labels are bilingual', () => {
    for (const table of [NODE_STATES, EDGE_STATES, METRICS]) {
      for (const [k, m] of Object.entries(table)) {
        assert.ok(typeof m.en === 'string' && m.en.length > 0, `${k}.en`);
        assert.ok(typeof m.ja === 'string' && m.ja.length > 0, `${k}.ja`);
      }
    }
  });

  test('detectLang picks Japanese for ja* locales and English otherwise', () => {
    assert.equal(detectLang(['ja-JP', 'en-US']), 'ja');
    assert.equal(detectLang('ja'), 'ja');
    assert.equal(detectLang(['en-GB', 'ja']), 'en');
    assert.equal(detectLang(['fr-FR', 'ja-JP']), 'ja');
    assert.equal(detectLang('fr'), 'en');
    assert.equal(detectLang([]), 'en');
    assert.equal(detectLang(undefined), 'en');
  });

  test('t() substitutes placeholders and falls back sensibly', () => {
    const key = Object.keys(STRINGS.en).find((k) => typeof STRINGS.en[k] === 'string' && placeholders(STRINGS.en[k]).length);
    const vars = Object.fromEntries(placeholders(STRINGS.en[key]).map((p, i) => [p, `<${i}>`]));
    for (const lang of LANGS) {
      const out = t(lang, key, vars);
      assert.doesNotMatch(out, /\{\w+\}/, `${lang}: all placeholders replaced`);
      for (const v of Object.values(vars)) assert.ok(out.includes(v));
    }
    assert.equal(t('xx', key, vars), t('en', key, vars), 'unknown language falls back to English');
    assert.equal(t('en', 'no-such-key'), 'no-such-key');
  });

  test('tr() picks a language from {en, ja} pairs', () => {
    assert.equal(tr('ja', { en: 'a', ja: 'あ' }), 'あ');
    assert.equal(tr('en', { en: 'a', ja: 'あ' }), 'a');
    assert.equal(tr('ja', { en: 'a' }), 'a');
    assert.equal(tr('ja', 'plain'), 'plain');
    assert.equal(tr('en', 3), '3');
    assert.equal(tr('en', null), '');
  });
});
