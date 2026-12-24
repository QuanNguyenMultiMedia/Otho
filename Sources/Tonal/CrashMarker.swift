import Foundation

/// Tells a crash from a Force Quit, which looks the same from outside. Force Quit runs no code in Otho; a crash does.
enum CrashMarker {
    /// Made ready beforehand: a signal handler can't allocate.
    private nonisolated(unsafe) static var path: UnsafeMutablePointer<CChar>?

    static func install(at file: URL) {
        path = strdup(file.path)
        // The main thread needs a stack of its own for this, or running out of stack would leave no marker.
        var stack = stack_t(ss_sp: malloc(Int(SIGSTKSZ)), ss_size: Int(SIGSTKSZ), ss_flags: 0)
        sigaltstack(&stack, nil)
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { sent in
            if let path = CrashMarker.path { close(open(path, O_CREAT | O_WRONLY, 0o644)) }
            // SA_RESETHAND has put the default back, so this ends Otho and macOS writes its crash report.
            kill(getpid(), sent)
        }
        action.sa_flags = Int32(SA_RESETHAND) | SA_ONSTACK
        for fault in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] { sigaction(fault, &action, nil) }
    }
}
