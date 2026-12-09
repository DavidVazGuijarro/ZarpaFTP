import XCTest
@testable import ZarpaFTP

final class FTPListParserTests: XCTestCase {

    func testMLSDBasic() {
        let text = """
        type=cdir;modify=20240101120000; .
        type=pdir;modify=20240101120000; ..
        type=dir;modify=20240315083045;unix.mode=0755; carpeta con espacios
        type=file;size=1234;modify=20240102101010;unix.mode=0644; informe final.pdf
        """
        let items = FTPListParser.parseMLSD(text, parent: "/web")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].name, "carpeta con espacios")
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[0].path, "/web/carpeta con espacios")
        XCTAssertEqual(items[0].permissions, "rwxr-xr-x")
        XCTAssertEqual(items[1].name, "informe final.pdf")
        XCTAssertEqual(items[1].size, 1234)
        XCTAssertFalse(items[1].isDirectory)
        XCTAssertNotNil(items[1].modified)
    }

    func testUnixList() {
        let text = """
        total 12
        drwxr-xr-x   2 david users     4096 Jan  5 12:34 public_html
        -rw-r--r--   1 david users     1024 Dec 24  2022 notas viejas.txt
        lrwxrwxrwx   1 david users       11 Jan  5 12:34 enlace -> public_html
        """
        let now = ISO8601DateFormatter().date(from: "2024-06-01T00:00:00Z")!
        let items = FTPListParser.parseList(text, parent: "/", now: now)
        XCTAssertEqual(items.map(\.name), ["public_html", "notas viejas.txt", "enlace"])
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[1].size, 1024)
        XCTAssertTrue(items[2].isSymlink)
        let cal = Calendar(identifier: .gregorian)
        XCTAssertEqual(cal.component(.year, from: items[1].modified!), 2022)
    }

    func testDOSList() {
        let text = """
        12-31-23  10:15PM       <DIR>          Documentos
        01-02-24  09:05AM              12345 leeme.txt
        """
        let items = FTPListParser.parseList(text, parent: "/", now: Date())
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[1].size, 12345)
    }

    func testRemotePaths() {
        XCTAssertEqual(RPath.join("/", "a"), "/a")
        XCTAssertEqual(RPath.join("/a", "b"), "/a/b")
        XCTAssertEqual(RPath.parent("/a/b"), "/a")
        XCTAssertEqual(RPath.parent("/a"), "/")
        XCTAssertEqual(RPath.parent("/"), "/")
        XCTAssertEqual(RPath.lastComponent("/a/b.txt"), "b.txt")
        XCTAssertEqual(RPath.normalize(" home/user/ "), "/home/user")
    }
}
