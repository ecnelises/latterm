import Foundation

/// Take an owned snapshot for each launch. Never walk the process's mutable
/// environ vector while other threads can replace it.
enum ChildProcessEnvironment {
    static func inherited(_ source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        source.filter { key, _ in
            key != "NSZombieEnabled" && key != "PrefersMallocStackLoggingLite" &&
                !key.hasPrefix("MallocStackLogging")
        }
    }

    static func entries(_ values: [String: String]) -> [String] {
        values.map { "\($0.key)=\($0.value)" }
    }
}

/// Shared by direct PTYs, dedicated helpers and the shared job server.
/// The shell's argument vector never makes a round trip through a string.
struct PTYLaunchPlan {
    let executable: String
    let argv: [String]
    let directory: String
    let environment: [String: String]

    init(path: String, arguments: [String], overrides: [AnyHashable: Any],
         shell: String?, disableBootstrap: Bool,
         inherited: [String: String] = ProcessInfo.processInfo.environment) {
        executable = (path as NSString).standardizingPath
        argv = [executable] + arguments
        directory = (overrides["PWD"] as? NSString)?.standardizingPath ?? NSHomeDirectory()
        var values = ChildProcessEnvironment.inherited(inherited)
        for (key, value) in overrides {
            guard let name = key as? String else { continue }
            values[name] = String(describing: value)
        }
        if disableBootstrap { values["ITERM2_DISABLE_BOOTSTRAP"] = "1" }
        if let shell { values["SHELL"] = shell }
        // A terminal starts its own shell level, even when launched from a shell.
        values.removeValue(forKey: "SHLVL")
        environment = values
    }

    static func terminalState(grid: VT100GridSize, points: NSSize, scale: CGFloat, utf8: Bool) -> iTermTTYState {
        let factor = scale > 0 && scale.isFinite ? scale : 1
        let cells = iTermTTYCellSizeMake(Double(grid.width), Double(grid.height))
        let pixels = iTermTTYPixelSizeMake(points.width * factor, points.height * factor)
        var state = iTermTTYState()
        iTermTTYStateInit(&state, cells, pixels, utf8 ? 1 : 0)
        return state
    }
}

extension PTYTask {
    @objc(startJob:arguments:environment:customShell:gridSize:viewSize:scaleFactor:utf8:completion:)
    func startJob(_ path: String, arguments: [String]?, environment: [AnyHashable: Any]?,
                  customShell: String?, grid: VT100GridSize, points: NSSize, scale: CGFloat,
                  utf8: Bool, completion: ((Bool) -> Void)?) {
        let arguments = arguments ?? []
        let overrides = environment ?? [:]
        RLog("Launching job with \(arguments.count) arguments, \(overrides.count) overrides, \(grid.width)x\(grid.height), utf8=\(utf8)")
        let manager = jobManager!
        let dedicated = (manager as? SingleJobManager)?.usesServer == true
        let plan = PTYLaunchPlan(path: path, arguments: arguments, overrides: overrides,
                                 shell: customShell ?? iTermOpenDirectory.userShell(),
                                 disableBootstrap: dedicated && !iTermAdvancedSettingsModel.bootstrapDaemon())
        let state = PTYLaunchPlan.terminalState(grid: grid, points: points, scale: scale, utf8: utf8)
        manager.forkAndExec(with: state, argpath: plan.executable, argv: plan.argv, initialPwd: plan.directory,
                            newEnviron: ChildProcessEnvironment.entries(plan.environment), task: self) { status, code in
            DispatchQueue.main.async {
                guard self.jobManager === manager else {
                    completion?(false)
                    return
                }
                self.didLaunch(status, code: code)
                completion?(status == .success)
            }
        }
    }

    @MainActor
    private func didLaunch(_ status: iTermJobManagerForkAndExecStatus, code: NSNumber?) {
        switch status {
        case .success:
            delegate?.taskDidChangeTTY(self)
        case .failedToFork:
            RLog("Unable to launch terminal process, system error \(code?.intValue ?? 0)")
            var error = NSLocalizedString("The terminal process couldn’t start.", comment: "Job launch failed")
            if let code, code.int32Value > 0 {
                error += " " + String(cString: strerror(code.int32Value))
            }
            let title = NSLocalizedString("Couldn’t start process", comment: "Job launch failure")
            _ = iTermNotificationController.sharedInstance()?.notify(title, withDescription: error)
            delegate?.taskDiedWithError(error)
        case .taskDiedImmediately, .serverError, .serverLaunchFailed:
            delegate?.taskDiedImmediately()
        @unknown default:
            delegate?.taskDiedImmediately()
        }
    }
}
