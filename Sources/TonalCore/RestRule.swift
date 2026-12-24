import Foundation

/// When a route stops for silence. Starting one again clips the first moment of sound, so it keeps running while
/// someone uses the Mac. A running route also keeps the Mac awake and a Bluetooth headset busy, so it can't run for good.
public enum RestRule {
    public static func shouldRest(silent: TimeInterval, userIdle: TimeInterval, isBluetooth: Bool) -> Bool {
        silent > 10 && (userIdle > 60 || (isBluetooth && silent > 60))
    }
}
