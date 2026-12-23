import Darwin
import XCTest
@testable import iTerm2SharedARC

final class PTYTaskLaunchTests: XCTestCase {
    func testLaunchKeepsArgumentBoundariesAndOverridesTheInheritedShellLevel() {
        let arguments = ["-c", "printf '%s' \"$1\"", "", "空 格=one=two", "a\nb", "$HOME"]
        let inherited = ["PLAIN": "base", "VALUE": "inherited", "SHELL": "/bin/old",
                         "SHLVL": "7", "NSZombieEnabled": "YES", "MallocStackLoggingNoCompact": "1",
                         "PrefersMallocStackLoggingLite": "1"]
        let plan = PTYLaunchPlan(path: "~/bin/tool", arguments: arguments,
                                 overrides: ["VALUE": "custom=a=b", "SHELL": "/bin/override",
                                             "PWD": "~/folder with spaces", "SHLVL": "12", "EMPTY": ""],
                                 shell: "/bin/chosen", disableBootstrap: true, inherited: inherited)
        XCTAssertEqual(plan.executable, NSHomeDirectory() + "/bin/tool")
        XCTAssertEqual(plan.argv, [plan.executable] + arguments)
        XCTAssertEqual(plan.directory, NSHomeDirectory() + "/folder with spaces")
        XCTAssertEqual(plan.environment, ["PLAIN": "base", "VALUE": "custom=a=b", "SHELL": "/bin/chosen",
                                          "PWD": "~/folder with spaces", "ITERM2_DISABLE_BOOTSTRAP": "1", "EMPTY": ""])
        XCTAssertTrue(ChildProcessEnvironment.entries(plan.environment).contains("VALUE=custom=a=b"))
        XCTAssertEqual(inherited["SHLVL"], "7")
    }

    func testMissingAccountShellKeepsTheExplicitShellAndIgnoresInheritedPWDForChdir() {
        let plan = PTYLaunchPlan(path: "bash", arguments: [], overrides: ["SHELL": "/bin/custom"],
                                 shell: nil, disableBootstrap: false, inherited: ["PWD": "/tmp", "SHLVL": "1"])
        XCTAssertEqual(plan.directory, NSHomeDirectory())
        XCTAssertEqual(plan.argv, ["bash"])
        XCTAssertEqual(plan.environment, ["PWD": "/tmp", "SHELL": "/bin/custom"])
    }

    func testCoprocessInheritanceFiltersDiagnosticsButPreservesShellLevel() {
        let source = ["SHLVL": "4", "NSZombieEnabled": "YES", "MallocStackLogging": "YES",
                      "MallocStackLoggingExtra": "YES", "X": "二=three", "X_MallocStackLogging": "ok"]
        XCTAssertEqual(ChildProcessEnvironment.inherited(source),
                       ["SHLVL": "4", "X": "二=three", "X_MallocStackLogging": "ok"])
    }

    func testPTYStartsWithCorrectPixelAndCellSizesAndEncoding() {
        for scale in [CGFloat(2), 1, 0, -1, .nan] {
            let tty = PTYLaunchPlan.terminalState(grid: VT100GridSizeMake(101, 29),
                                                  points: NSSize(width: 900, height: 490),
                                                  scale: scale, utf8: true)
            XCTAssertEqual(tty.win.ws_col, 101)
            XCTAssertEqual(tty.win.ws_row, 29)
            XCTAssertEqual(tty.win.ws_xpixel, scale == 2 ? 1800 : 900)
            XCTAssertEqual(tty.win.ws_ypixel, scale == 2 ? 980 : 490)
            XCTAssertNotEqual(tty.term.c_iflag & tcflag_t(IUTF8), 0)
        }
        let plain = PTYLaunchPlan.terminalState(grid: VT100GridSizeMake(90, 40),
                                                points: NSSize(width: 65536, height: 24),
                                                scale: 2, utf8: false)
        XCTAssertEqual(plain.win.ws_xpixel, UInt16.max)
        XCTAssertEqual(plain.term.c_iflag & tcflag_t(IUTF8), 0)
    }
}
