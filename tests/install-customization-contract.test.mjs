import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('app-page Get exposes the selected install customization and keeps rows unchanged', () => {
  const store = read('BatSign/Views/Common/BSStore.swift');
  const detail = read('BatSign/Views/Sources/Apps/Detail/SourceAppsDetailView.swift');
  const customization = read('BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift');
  assert.match(store, /BSInstallCustomizationView/);
  assert.match(store, /case options\s*\n\s*case edit\(BSInstallCustomizationField\)/);
  assert.match(store, /\.sheet\(item: \$activeSheet\)/);
  assert.match(store, /case \.options:\s*_installOptionsSheet/);
  assert.match(store, /case \.edit\(let field\):\s*BSInstallCustomizationView\(app: app, field: field, initialCustomization: customization\)/);
  assert.match(store, /BSInstallOptionsSummary\(customization: customization\) \{ field in\s*activeSheet = \.edit\(field\)/);
  assert.match(store, /Button\("Edit"\) \{ onEdit\(field\) \}/);
  assert.match(store, /case \.get:\s*_startCustomizedDownload\(customization\)/);
  assert.match(store, /startDownload\([\s\S]*?signingOptions:/);
  assert.match(detail, /BSGetPill\([\s\S]*appPageStyle: true/);
  assert.match(customization, /Install as a copy/);
  assert.match(customization, /Bundle ID/);
  assert.match(customization, /Choose from Photos/);
  assert.match(customization, /Choose from Files/);
  assert.doesNotMatch(store, /SigningTweaksView/);
});

test('per-install options and icon data cross download, import, and signing queue', () => {
  const download = read('BatSign/Backend/Observable/DownloadManager.swift');
  const importer = read('BatSign/Utilities/Handlers/AppFileHandler.swift');
  const autoSign = read('BatSign/Backend/Observable/AutoSignManager.swift');
  assert.match(download, /var signingOptions: Options\?/);
  assert.match(download, /var signingIconData: Data\?/);
  assert.match(download, /signingOptions: Options\? = nil/);
  assert.match(download, /signingIconData: Data\? = nil/);
  assert.match(importer, /self\._signingOptions = download\?\.signingOptions \?\? pending\?\.signingOptions/);
  assert.match(importer, /self\._signingIconData = download\?\.signingIconData \?\? pending\?\.signingIconData/);
  assert.match(importer, /enqueueImported\([\s\S]*options: _signingOptions/);
  assert.match(importer, /iconData: _signingIconData/);
  assert.match(autoSign, /var iconData: Data\?/);
  assert.match(autoSign, /options: options/);
  assert.match(autoSign, /icon: job\.iconData\.flatMap \{ UIImage\(data: \$0\) \}/);
});

test('signing sheet keeps identity, certificate and install action only', () => {
  const signing = read('BatSign/Views/Signing/SigningView.swift');
  assert.match(signing, /_identitySection\(for: app\)/);
  assert.match(signing, /_cert\(\)/);
  assert.doesNotMatch(signing, /_customizationProperties\(for: app\)/);
  assert.doesNotMatch(signing, /SigningTweaksView\(/);
  assert.doesNotMatch(signing, /SigningDylibView\(/);
  assert.doesNotMatch(signing, /SigningFrameworksView\(/);
});
