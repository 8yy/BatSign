"""Execute the production Swift filter with lightweight value fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'BatSign/Views/Common/BSAppList.swift').read_text()
start = source.index('static func filter(')
brace = source.index('{', start)
depth = 1
end = brace + 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
method = source[start:end]
program = '''import Foundation
struct BSAppItem { let searchBlob: String }
enum BSFold {
 static func fold(_ text: String) -> String {
  text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
 }
}
enum Subject {
''' + method + '''
}
let entries = (0..<150).map { BSAppItem(searchBlob: "app \\($0) source") }
precondition(Subject.filter(entries, query: "app").count == 150)
precondition(Subject.filter(entries, query: "APP").count == 150)
precondition(Subject.filter(entries, query: "").count == 150)
precondition(Subject.filter(entries, query: "not-present").isEmpty)
precondition(Subject.filter(entries, query: "app", limit: 20).count == 20)
let accent = [BSAppItem(searchBlob: BSFold.fold("Café Publisher"))]
precondition(Subject.filter(accent, query: "CAFE").count == 1)
print("PASS: production Swift filter returns all 150 matches, case/diacritic folding, empty query, no matches, explicit preview limit")
'''
with tempfile.TemporaryDirectory() as tmp:
    file = Path(tmp) / 'filter.swift'
    binary = Path(tmp) / 'filter'
    file.write_text(program)
    subprocess.run(['xcrun', 'swiftc', str(file), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
