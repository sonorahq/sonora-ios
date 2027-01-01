import Foundation

/// Runs `act` once what has changed so far is on its way to the screen. Core Animation hands a frame
/// over right before the main thread goes to sleep, and this comes after it.
@MainActor
func afterFrame(_ act: @escaping @MainActor () -> Void) {
    let late = 3_000_000
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, late) { _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated(act) }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
}
