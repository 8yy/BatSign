import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(new URL(`../BatSign/Views/${path}`, import.meta.url), 'utf8');
const library = read('Library/LibraryView.swift');
const signing = read('Signing/SigningView.swift');
const addCertificate = read('Settings/Certificates/CertificatesAddView.swift');

// Source contracts for SwiftUI composition; no iOS build, device, or signing key required.
test('signed Library rows offer exact-record Install instead of an unverified Open', () => {
	assert.ok(/_appSection\(title: Scope\.signed\.title, apps: _filteredSigned\)/.test(library), 'signed section should use the Signed scope title');
	assert.match(library, /case \.signed:\s*return "Signed"/);
	assert.match(library, /if app\.isSigned \{\s*(?:\/\/[^\n]+\n\s*)?WSActionButton\(title: "Install", action: onInstall\)\s*\} else if let update/);
	assert.doesNotMatch(library, /title: "Open"|Label\("Open"|UIApplication\.(?:try)?openApp|BSDeviceApps\./i);
	assert.match(library, /onInstall: \{ _selectedInstallAppPresenting = AnyApp\(base: app\) \}/);
	assert.match(library, /\.sheet\(item: \$_selectedInstallAppPresenting[^\n]+\{ app in\s*InstallPreviewView\(app: app\.base, isSharing: app\.archive\)/);
	const contextMenu = library.slice(library.indexOf('private func _contextActions('), library.indexOf('private func _emptyCard('));
	assert.match(contextMenu, /if let update = updateManager\.update\(for: app\) \{\s*Button \{\s*_startUpdateDownload\(update\)\s*\} label: \{\s*Label\("Update"/);
});

test('Library keeps import actions and pending signed-result routing distinct', () => {
	assert.match(library, /_appSection\(title: "Imported", apps: _filteredImported\)/);
	assert.match(library, /Button\(\.localized\("Import from Files"\)/);
	assert.match(library, /Button\(\.localized\("Import from Link"\)/);
	assert.match(library, /else if _autoSign\.isAutoSignEnabled \{\s*\/\/[^\n]*\n\s*WSActionButton\(title: "Get"[^\n]+\{\s*_autoSign\.enqueue\(app: app, reason: \.autoSign\)/);
	assert.match(library, /Button\(action: onOptions\)/);
	assert.match(library, /WSActionButton\(title: "Get", systemImage: "arrow.down.circle", action: onGet\)/);
	assert.match(library, /onGet: \{\s*guard !_autoSign\.isAutoSignEnabled else \{ return \}\s*let accepted = _autoSign\.enqueue\(app: app, reason: \.autoSign, force: true\)/);
	assert.match(library, /onOptions: \{ _selectedSigningAppPresenting = AnyApp\(base: app\) \}/);
	assert.match(signing, /onSigned: \{ signedAppID = \$0 \}/);
	assert.match(signing, /BSTabSelection\.shared\.requestSignedInstall\(signedAppID\)/);
	assert.match(library, /guard let result = _signedApps\.first\(where: \{ !\$0\.isDeleted && \$0\.uuid == id \}\) else \{\s*_missingSignedResult = true\s*return\s*\}\s*_selectedInstallAppPresenting = AnyApp\(base: result\)/);
});

test('missing certificate links to the temporary picker, with Add available in picker mode', () => {
	const row = signing.slice(signing.indexOf('private func _cert()'), signing.indexOf('private func _customizationProperties'));
	assert.match(row, /NavigationLink \{\s*CertificatesView\(selectedCert: Binding\(get: \{ _temporaryCertificate \}, set: \{ index in\s*_temporaryCertificate = index\s*_temporaryCertificateUUID = certificates\.indices\.contains\(index\) \? certificates\[index\]\.uuid : nil/);
	assert.match(row, /BSCornerButton\(glyph: \.plus, label: \.localized\("Add Certificate"\)\) \{\s*_isAddingCertificatePresenting = true/);
	assert.match(row, /\.sheet\(isPresented: \$_isAddingCertificatePresenting\) \{\s*CertificatesAddView\(\)/);
	assert.match(row, /\} label: \{[\s\S]*Text\(\.localized\("Choose Certificate"\)\)[\s\S]*_chevron\(\)/);
	assert.match(signing, /__temporaryCertificate = State\(initialValue: identity == nil \? -1 : storedCert\)/);
	assert.match(signing, /guard !_didInitializeOptions else \{ return \}\s*_didInitializeOptions = true/);
	assert.match(signing, /_selectedCert\(\) != nil \|\| _temporaryOptions\.signingOption != \.default/);
});

test('ambiguous P12 check failures stay on the form with recovery guidance', () => {
	assert.match(addCertificate, /"Couldn’t Open Certificate"/);
	assert.doesNotMatch(addCertificate, /"Bad Password"/);
	assert.match(addCertificate, /guard certificateCanBeOpened else \{\s*_isSavingCertificate = false\s*_presentImportError\(\.localized\("[^"\n]*password[^"\n]*reselect[^"\n]*"\), kind: \.cannotOpen\)\s*return\s*\}\s*BSCore\.handleCertificateFiles\(/);
	assert.match(addCertificate, /BSCore\.checkPasswordForCertificate\(for: p12URL, with: password, using: provisionURL\)/);
});
