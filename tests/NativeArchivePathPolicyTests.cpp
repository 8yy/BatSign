#include <cstdlib>
#include <iostream>
#include <string>

// Standalone contract for the path policy expected by the engine.s extraction
// boundary. This is intentionally not a substitute for testing the missing
// engine integration header; the runner reports that gap explicitly.
static bool IsSafeZipEntryPath(const std::string& path) {
    if (path.empty() || path.find('\0') != std::string::npos) return false;
    if (path.front() == '/' || path.front() == '\\') return false;
    if (path.size() >= 2 &&
        ((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) &&
        path[1] == ':') return false;
    if (path.find('\\') != std::string::npos) return false;
    std::size_t start = 0;
    while (start <= path.size()) {
        const auto end = path.find('/', start);
        const auto part = path.substr(start, end == std::string::npos ? std::string::npos : end - start);
        if (part.empty() || part == "." || part == "..") {
            // A trailing slash is valid for a directory entry; interior empty
            // components are rejected to avoid ambiguous normalization.
            if (!(end == std::string::npos && part.empty() && !path.empty() && path.back() == '/')) return false;
        }
        if (end == std::string::npos) break;
        start = end + 1;
    }
    return true;
}

static void expect(bool condition, const char* message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

int main() {
    expect(IsSafeZipEntryPath("Payload/BatSign.app/Info.plist"), "normal IPA entry must be accepted");
    expect(IsSafeZipEntryPath("Frameworks/Example.framework/"), "directory names should be accepted");
    expect(!IsSafeZipEntryPath(""), "empty entry must be rejected");
    expect(!IsSafeZipEntryPath("../outside"), "parent traversal must be rejected");
    expect(!IsSafeZipEntryPath("Payload/../../outside"), "nested traversal must be rejected");
    expect(!IsSafeZipEntryPath("/absolute/path"), "absolute path must be rejected");
    expect(!IsSafeZipEntryPath("\\\\server\\share"), "UNC/backslash path must be rejected");
    expect(!IsSafeZipEntryPath("C:/outside"), "drive-qualified path must be rejected");
    expect(!IsSafeZipEntryPath("Payload/./Info.plist"), "dot components must be rejected");
    expect(!IsSafeZipEntryPath(std::string("Payload/Bad\0Name", 15)), "embedded NUL must be rejected");
    expect(!IsSafeZipEntryPath("Payload//Info.plist"), "empty interior component must be rejected");
    std::cout << "PASS: standalone native ZIP path-policy tests (engine integration remains unavailable)\n";
}
