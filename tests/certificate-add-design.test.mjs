import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = readFileSync(new URL('../BatSign/Views/Settings/Certificates/CertificatesAddView.swift', import.meta.url), 'utf8');

test('certificate add uses quiet native groups and plain Save', () => {
  assert.match(source, /Form\s*\{/);
  assert.match(source, /navigationTitle\(String\.localized\("Add certificate"\)\)/);
  assert.match(source, /Section\s*\{[\s\S]*SecureField[\s\S]*header:\s*\{/);
  assert.doesNotMatch(source, /Image\(systemName:|bsGlass\(|bsCard\(/);
  assert.match(source, /Button\(\.localized\("Save"\)\)/);
});

test('file rows remain replaceable and certificate validation is preserved', () => {
  assert.doesNotMatch(source, /\.disabled\(file != nil\)/);
  assert.match(source, /allowedContentTypes: \[UTType\.p12\]/);
  assert.match(source, /allowedContentTypes: \[UTType\.mobileProvision\]/);
  assert.match(source, /BSCore\.checkPasswordForCertificate/);
  assert.match(source, /BSCore\.handleCertificateFiles/);
  assert.match(source, /disabled\(saveButtonDisabled \|\| _isSavingCertificate\)/);
});
