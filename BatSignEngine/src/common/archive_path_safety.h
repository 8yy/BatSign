#pragma once

#include <string>

// Validate a ZIP member name before it is joined to an extraction root.
// Directory names may end in one slash, but all other empty, dot, traversal,
// absolute, drive-qualified, and backslash-based paths are rejected.
inline bool IsSafeZipEntryPath(const std::string& path) {
	if (path.empty() || path.find('\0') != std::string::npos) return false;
	if (path.front() == '/' || path.front() == '\\') return false;
	if (path.find('\\') != std::string::npos) return false;
	if (path.size() >= 2 &&
		((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) &&
		path[1] == ':') return false;

	std::size_t start = 0;
	while (start < path.size()) {
		const std::size_t separator = path.find('/', start);
		const std::size_t end = separator == std::string::npos ? path.size() : separator;
		const std::string component = path.substr(start, end - start);
		if (component.empty() || component == "." || component == "..") return false;
		if (separator == std::string::npos) return true;
		if (separator == path.size() - 1) return true; // directory trailing slash
		start = separator + 1;
	}
	return false;
}
