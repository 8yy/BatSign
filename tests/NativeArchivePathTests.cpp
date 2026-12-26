#include <iostream>
#include <string>
#include "../BatSignEngine/src/common/archive_path_safety.h"

static void expect(bool condition, const char* message)
{
	if (!condition) {
		std::cerr << "FAIL: " << message << '\n';
		std::exit(EXIT_FAILURE);
	}
}

int main()
{
	expect(IsSafeZipEntryPath("Payload/BatSign.app/Info.plist"), "normal IPA entry must be accepted");
	expect(IsSafeZipEntryPath("Frameworks/Example.framework/"), "directory names are expected to be normalized before checking");
	expect(!IsSafeZipEntryPath(""), "empty entry must be rejected");
	expect(!IsSafeZipEntryPath("../outside"), "parent traversal must be rejected");
	expect(!IsSafeZipEntryPath("Payload/../../outside"), "nested parent traversal must be rejected");
	expect(!IsSafeZipEntryPath("/absolute/path"), "absolute path must be rejected");
	expect(!IsSafeZipEntryPath("\\\\server\\share"), "UNC/backslash path must be rejected");
	expect(!IsSafeZipEntryPath("C:/outside"), "drive-qualified path must be rejected");
	expect(!IsSafeZipEntryPath("Payload/./Info.plist"), "dot path components must be rejected");
	expect(!IsSafeZipEntryPath(std::string("Payload/Bad\0Name", 15)), "embedded NUL must be rejected");
	std::cout << "PASS: native ZIP member path safety tests\n";
	return EXIT_SUCCESS;
}
