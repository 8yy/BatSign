const fields = ['bundleid', 'name', 'version', 'fetchurl'];
const assetURL = /^(?:http:\/\/127\.0\.0\.1|https:\/\/(?:batsign\.localhost|127\.0\.0\.1)):([1-9]\d{0,4})\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.ipa$(?![\s\S])/i;
const xmlIllegal = /[^\u0009\u000a\u000d\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/u;
const entities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;', '\r': '&#13;' };

function escapeXML(value) {
  return value.replace(/[&<>"'\r]/g, (character) => entities[character]);
}

function respond(body, status, headers = {}) {
  return new Response(body, { status, headers: { 'Cache-Control': 'no-store', ...headers } });
}

function validText(value, limit) {
  return value.length <= limit && value.trim() !== '' && !xmlIllegal.test(value);
}

export default {
  fetch(request) {
    const invalid = () => respond('Invalid manifest request.', 400);
    if (request.url.length > 4096) return invalid();
    const { pathname, searchParams } = new URL(request.url);
    if (pathname !== '/genPlist') return respond('Not found.', 404);
    if (request.method !== 'GET') return respond('Method not allowed.', 405, { Allow: 'GET' });
    if (searchParams.size !== fields.length || !fields.every((key) => searchParams.has(key))) {
      return invalid();
    }

    const [bundleID, name, version, payload] = fields.map((key) => searchParams.get(key));
    const match = assetURL.exec(payload);
    if (bundleID.length > 255 || !/^[A-Za-z0-9]/.test(bundleID) || /[^A-Za-z0-9.-]/.test(bundleID)
        || !validText(name, 256) || !validText(version, 64) || !match || Number(match[1]) > 65535) {
      return invalid();
    }

    const xml = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict><key>items</key><array><dict>
  <key>assets</key><array><dict>
    <key>kind</key><string>software-package</string>
    <key>url</key><string>${escapeXML(payload)}</string>
  </dict></array>
  <key>metadata</key><dict>
    <key>bundle-identifier</key><string>${escapeXML(bundleID)}</string>
    <key>bundle-version</key><string>${escapeXML(version)}</string>
    <key>kind</key><string>software</string>
    <key>title</key><string>${escapeXML(name)}</string>
  </dict>
</dict></array></dict>
</plist>
`;
    return respond(xml, 200, { 'Content-Type': 'application/xml; charset=utf-8' });
  },
};
