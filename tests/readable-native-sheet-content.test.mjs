import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = path => readFileSync(new URL(`../BatSign/Views/${path}`, import.meta.url), 'utf8');
const library = read('Library/LibraryView.swift');
const certificate = read('Settings/Certificates/CertificatesAddView.swift');
const customization = read('Sources/Apps/Detail/InstallCustomization.swift');
const between = (source, start, end) => {
  const offset = source.indexOf(start);
  assert.ok(offset >= 0, `Missing section: ${start}`);
  const limit = source.indexOf(end, offset + start.length);
  assert.ok(limit > offset, `Missing section boundary: ${end}`);
  return source.slice(offset, limit);
};

test('Library install preview can expand rather than clipping at 200 points', () => {
  const preview = between(library, 'InstallPreviewView(app:', '.sheet(item: $_selectedSigningAppPresenting');
  assert.ok(/\.presentationDetents\(\[\.medium, \.large\]\)/.test(preview), 'Preview needs medium and large native detents');
  assert.ok(/\.bsLiquidGlassSheet\(\)/.test(preview), 'Preview must keep glass presentation');
  assert.ok(!/\.height\(200\)/.test(preview), 'Preview must not force a 200-point height');
});

test('URL import keeps its compact detent and offers large expansion', () => {
  const sheet = between(library, '_URLImportSheet(address:', '// The one alert');
  assert.ok(/\.presentationDetents\(\[\.fraction\(0\.42\), \.medium, \.large\]\)/.test(sheet), 'URL entry needs a large detent as well as compact sizes');
  assert.ok(/\.bsLiquidGlassSheet\(\)/.test(sheet), 'URL entry must keep glass presentation');
});

test('URL import content scrolls and its field grows with text size', () => {
  const sheet = between(library, 'private struct _URLImportSheet: View', '// MARK: - The row');
  const body = sheet.slice(sheet.indexOf('var body: some View'));
  assert.ok(/var body: some View\s*\{\s*ScrollView\s*\{/.test(body), 'URL fields and actions must be inside a scroll view');
  assert.ok(/\.frame\(minHeight: BS\.controlHeight\)/.test(body), 'URL field must use a minimum, not fixed, control height');
  assert.ok(!/\.frame\(height: BS\.controlHeight\)/.test(body), 'URL field must not clip large text');
});

test('certificate Form hides its own opaque scroll background', () => {
  assert.ok(/\}\s*\.scrollContentBackground\(\.hidden\)\s*\.disabled\(_isSavingCertificate\)/.test(certificate), 'Hide the Form background locally without changing save gating');
});

test('icon dialog uses a native button and a stable Photos picker presenter', () => {
  const dialog = between(customization, '.confirmationDialog("App Icon"', '.fileImporter(');
  assert.ok(/@State private var presentingPhotos = false/.test(customization), 'Photos presentation needs independent state');
  assert.ok(/Button\("Choose from Photos"\)\s*\{\s*presentingPhotos = true\s*\}/.test(dialog), 'Confirmation dialog must offer a supported native button');
  assert.ok(!/PhotosPicker\(/.test(dialog), 'Do not embed a PhotosPicker control in confirmation dialog actions');
  assert.ok(/\.photosPicker\(isPresented: \$presentingPhotos, selection: \$photo, matching: \.images\)/.test(dialog), 'Attach the system Photos picker to the stable view modifier chain');
});

test('sheet layout fixes preserve validation, bounded icon loading, and draft callbacks', () => {
  const urlSheet = between(library, 'private struct _URLImportSheet: View', '// MARK: - The row');
  assert.ok(/scheme == "http" \|\| scheme == "https"/.test(urlSheet));
  assert.ok(/url\.host != nil/.test(urlSheet));
  assert.ok(/guard let url = parsedURL else \{ return \}\s*onDownload\(url\)\s*dismiss\(\)/.test(urlSheet));
  assert.ok(/\.disabled\(parsedURL == nil\)/.test(urlSheet));
  assert.ok(/address = ""\s*dismiss\(\)/.test(urlSheet));
  assert.ok(/maximumBytes = 10 \* 1024 \* 1024/.test(customization));
  assert.ok(/read\(upToCount: maximumBytes \+ 1\)/.test(customization));
  assert.ok(/width \* height <= 64 \* 1024 \* 1024/.test(customization));
  assert.ok(/FileRepresentation\(importedContentType: \.image\)/.test(customization));
  assert.ok(/loadTransferable\(type: BSInstallIconTransfer\.self\)/.test(customization));
  assert.ok(/onDraftChange\?\(nil\)/.test(customization));
  assert.ok(/onDraftChange\?\(updated\)/.test(customization));
  assert.match(customization, /case \.name:\s*guard validName else/);
  assert.match(customization, /case \.bundleIdentifier, \.duplicate:\s*guard validBundleIdentifier else/);
  assert.match(customization, /case \.icon:\s*break/);
  assert.ok(/onConfirm\(customization\)/.test(customization));
});
