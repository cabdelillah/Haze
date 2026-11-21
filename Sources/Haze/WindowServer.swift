import Foundation

// Private CoreGraphics Services (SkyLight) calls, re-exported by CoreGraphics.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSSetWindowTags")
private func CGSSetWindowTags(_ cid: Int32, _ wid: Int32, _ tags: UnsafePointer<UInt32>, _ maxTagSize: Int32) -> Int32

enum WindowServer {
    /// Sets one bit of a window's 64-bit tag field. Monocle sets bit 48 on its overlay;
    /// what that bit means is undocumented.
    static func setTag(bit: Int, on windowNumber: Int) {
        guard (0..<64).contains(bit), let wid = Int32(exactly: windowNumber) else { return }
        var tags: [UInt32] = [0, 0]
        tags[bit / 32] = 1 << UInt32(bit % 32)
        _ = CGSSetWindowTags(CGSMainConnectionID(), wid, tags, 64)
    }
}
