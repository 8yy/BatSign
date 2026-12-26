#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
openssl_bin="$(command -v openssl)"
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/certificate-parser-tests.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT
key="$tmpdir/key.pem"
cert="$tmpdir/certificate.pem"
p12="$tmpdir/identity.p12"
provision="$tmpdir/provision.cms"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

"$openssl_bin" req -x509 -newkey rsa:2048 -nodes -keyout "$key" -out "$cert" -subj '/CN=Certificate Parser Regression' -days 1 >/dev/null 2>&1
"$openssl_bin" pkcs12 -export -inkey "$key" -in "$cert" -out "$p12" -passout 'pass:correct-horse' >/dev/null 2>&1
"$openssl_bin" pkcs12 -in "$p12" -noout -passin 'pass:correct-horse' >/dev/null 2>&1 || fail 'valid PKCS#12 rejected its correct password'
if "$openssl_bin" pkcs12 -in "$p12" -noout -passin 'pass:wrong-password' >/dev/null 2>&1; then fail 'valid PKCS#12 accepted the wrong password'; fi
if "$openssl_bin" pkcs12 -in "$cert" -noout -passin 'pass:correct-horse' >/dev/null 2>&1; then fail 'non-PKCS#12 certificate accepted as PKCS#12'; fi

for malformed in empty truncated invalid; do
  case "$malformed" in
    empty) : > "$provision" ;;
    truncated) printf '\060\202\377\377\002\001\001' > "$provision" ;;
    invalid) head -c 4096 /dev/urandom > "$provision" ;;
  esac
  if "$openssl_bin" cms -inform DER -in "$provision" -cmsout -print >/dev/null 2>&1; then fail "malformed CMS ($malformed) unexpectedly parsed"; fi
done

# Exercise the OCSP status contract with deterministic DER responses generated
# locally. A successful ASN.1 decode is not the same as a successful OCSP
# response: protocol-level error statuses are valid DER but carry no basic data.
ocsp_probe="$tmpdir/ocsp-status-probe.c"
cat > "$ocsp_probe" <<'C'
#include <stdio.h>
#include <openssl/ocsp.h>
#include <openssl/err.h>

int main(void) {
    const int statuses[] = {
        OCSP_RESPONSE_STATUS_SUCCESSFUL,
        OCSP_RESPONSE_STATUS_MALFORMEDREQUEST,
        OCSP_RESPONSE_STATUS_INTERNALERROR,
        OCSP_RESPONSE_STATUS_TRYLATER,
        OCSP_RESPONSE_STATUS_SIGREQUIRED,
        OCSP_RESPONSE_STATUS_UNAUTHORIZED
    };
    for (size_t i = 0; i < sizeof(statuses) / sizeof(statuses[0]); ++i) {
        OCSP_RESPONSE *created = OCSP_response_create(statuses[i], NULL);
        if (!created) {
            fprintf(stderr, "FAIL: could not create OCSP status %d\n", statuses[i]);
            ERR_print_errors_fp(stderr);
            return 2;
        }
        unsigned char *der = NULL;
        const int len = i2d_OCSP_RESPONSE(created, &der);
        if (len <= 0 || !der) {
            fprintf(stderr, "FAIL: could not encode OCSP status %d\n", statuses[i]);
            OCSP_RESPONSE_free(created);
            OPENSSL_free(der);
            return 3;
        }
        const unsigned char *cursor = der;
        OCSP_RESPONSE *decoded = d2i_OCSP_RESPONSE(NULL, &cursor, len);
        const int complete = decoded != NULL && cursor == der + len;
        const int actual_status = decoded ? OCSP_response_status(decoded) : -1;
        OCSP_BASICRESP *basic = complete ? OCSP_response_get1_basic(decoded) : NULL;
        const int has_basic = basic != NULL;
        if (basic) OCSP_BASICRESP_free(basic);
        if (decoded) OCSP_RESPONSE_free(decoded);
        OCSP_RESPONSE_free(created);
        OPENSSL_free(der);
        if (!complete || actual_status != statuses[i]) {
            fprintf(stderr, "FAIL: OCSP status %d did not round-trip as complete DER (actual %d)\n", statuses[i], actual_status);
            return 4;
        }
        if (has_basic) {
            fprintf(stderr, "FAIL: non-success OCSP status %d unexpectedly has basic data\n", statuses[i]);
            return 5;
        }
    }
    puts("PASS: DER-valid OCSP status fixtures distinguish envelope decoding from responder success");
    return 0;
}
C
openssl_prefix=""
for candidate in "$(brew --prefix openssl@3 2>/dev/null || true)" "$(brew --prefix openssl 2>/dev/null || true)"; do
  if [[ -n "$candidate" && -f "$candidate/include/openssl/ocsp.h" && -f "$candidate/lib/libcrypto.dylib" ]]; then
    openssl_prefix="$candidate"
    break
  fi
done
if [[ -z "$openssl_prefix" ]]; then
  printf 'BLOCKED: no Homebrew OpenSSL development headers/library found; OCSP local-fixture test not run\n' >&2
else
  "${CC:-clang}" -Wall -Wextra -Werror -I"$openssl_prefix/include" "$ocsp_probe" -L"$openssl_prefix/lib" -Wl,-rpath,"$openssl_prefix/lib" -lcrypto -o "$tmpdir/ocsp-status-probe"
  "$tmpdir/ocsp-status-probe"
fi

native_source="$repo_root/BatSignEngine/src/openssl_tools.mm"
# The certificate system is upstream-1:1. These gates assert the upstream
# contract, not local hardening: MAC verification only in p12_password_check,
# the legacy warm-up helpers kept verbatim, and no identity extraction.
p12_helper="$(sed -n '/bool p12_password_check(NSString \*file, NSString \*pass)/,/^}/p' "$native_source")"
printf '%s\n' "$p12_helper" | rg -q 'PKCS12_verify_mac\(p12, NULL, 0\)' || fail 'password validation must accept the upstream empty-password MAC path'
printf '%s\n' "$p12_helper" | rg -q 'PKCS12_verify_mac\(p12, strPass\.c_str\(\), -1\)' || fail 'password validation must verify the supplied password MAC upstream-style'
if printf '%s\n' "$p12_helper" | rg -q 'PKCS12_parse'; then fail 'password validation must not extract identities; upstream validates the MAC only'; fi
cms_helper="$(sed -n '/void password_check_fix_WHAT_THE_FUCK(NSString \*path)/,/^}/p' "$native_source")"
printf '%s\n' "$cms_helper" | rg -q 'd2i_CMS_bio\(in, NULL\)' || fail 'provisioning warm-up parser must remain the upstream implementation'
cms_free_helper="$(sed -n '/void password_check_fix_WHAT_THE_FUCK_free(NSString \*path)/,/^}/p' "$native_source")"
printf '%s\n' "$cms_free_helper" | rg -q 'BIO_free\(in\)' || fail 'warm-up teardown must free its BIO'
printf '%s\n' "$cms_free_helper" | rg -q 'CMS_ContentInfo_free\(cms\)' || fail 'warm-up teardown must free the parsed CMS'
swift_core="$repo_root/BatSign/Utilities/BSCore.swift"
check_body="$(sed -n '/static func checkPasswordForCertificate(/,/^	}/p' "$swift_core")"
printf '%s\n' "$check_body" | rg -q 'password_check_fix_WHAT_THE_FUCK\(provision\.path\)' || fail 'certificate selection must run the upstream provisioning warm-up before the MAC check'
printf '%s\n' "$check_body" | rg -q 'password_check_fix_WHAT_THE_FUCK_free\(provision\.path\)' || fail 'certificate selection must tear the warm-up parser down'
swift_handler="$repo_root/BatSign/Utilities/Handlers/CertificateFileHandler.swift"
printf '%s\n' "$(cat "$swift_handler")" | rg -q 'CertificateReader\(provision\)\.decoded' || fail 'certificate import must keep the upstream provision decode path'
printf 'PASS: PKCS#12 valid/wrong-password and malformed CMS fixtures; upstream native invariants\n'
