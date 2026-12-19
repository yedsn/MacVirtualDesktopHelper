import AppKit

// Simulate the +1 result of each dynamically loaded Copy function. The probe
// belongs to the array itself, including when the array has no elements.
private var response: [Any]?
private var probeKey: UInt8 = 0
private var created = 0
private var released = 0
private final class ReleaseProbe {
    deinit { released += 1 }
}

private func copyResponse() -> Unmanaged<CFArray>? {
    guard let response else { return nil }
    let array = NSMutableArray(array: response)
    objc_setAssociatedObject(array, &probeKey, ReleaseProbe(), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    created += 1
    return .passRetained(array as CFArray)
}

private func lookup(_ handle: UnsafeMutableRawPointer, _ name: String) -> UnsafeMutableRawPointer? {
    switch name {
    case "CGSMainConnectionID":
        let fn: @convention(c) () -> UInt32 = { 1 }
        return unsafeBitCast(fn, to: UnsafeMutableRawPointer.self)
    case "SLSSpaceGetType":
        let fn: @convention(c) (UInt32, UInt64) -> Int32 = { _, id in id == 99 ? 4 : 0 }
        return unsafeBitCast(fn, to: UnsafeMutableRawPointer.self)
    case "CGSCopyManagedDisplaySpaces":
        let fn: @convention(c) (UInt32) -> Unmanaged<CFArray>? = { _ in copyResponse() }
        return unsafeBitCast(fn, to: UnsafeMutableRawPointer.self)
    case "SLSCopyWindowsWithOptionsAndTags":
        let fn: @convention(c) (UInt32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>,
                                UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>? = { _, _, _, _, _, _ in copyResponse() }
        return unsafeBitCast(fn, to: UnsafeMutableRawPointer.self)
    case "SLSCopySpacesForWindows":
        let fn: @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>? = { _, _, _ in copyResponse() }
        return unsafeBitCast(fn, to: UnsafeMutableRawPointer.self)
    default:
        return dlsym(handle, name)
    }
}

private func check(_ data: [Any]?, _ calls: Int, _ body: () -> Void) {
    let before = created
    response = data
    autoreleasepool(invoking: body)
    response = nil
    precondition(created == before + (data == nil ? 0 : calls))
    precondition(released == created, "A Copy result survived its last use")
}

@main struct SkyLightServiceTests {
    static func main() throws {
        let service = try SkyLightService(lookup: lookup)
        let display: [String: Any] = ["Display Identifier": "A", "Current Space": ["id64": 8],
                                      "Spaces": [["id64": 9], ["id64": 99], ["id64": 8]]]
        let fullScreen: [String: Any] = ["Display Identifier": "B", "Current Space": ["id64": 99]]
        for _ in 0..<20 {
            for invalid: [Any]? in [nil, [], ["malformed"]] {
                check(invalid, 4) {
                    precondition(service.spaces().isEmpty)
                    precondition(service.currentSpace(displayUUID: "A") == nil)
                    precondition(service.windowIDs(on: 8).isEmpty)
                    precondition(service.spaceIDs(for: 2).isEmpty)
                }
            }
            check([display, fullScreen], 4) {
                precondition(service.currentSpace(displayUUID: "unknown") == nil)
                precondition(service.currentSpace(displayUUID: "B")?.isRegular == false)
                precondition(service.currentSpace(displayUUID: "A")?.id == 8)
                let spaces = service.spaces()
                precondition(spaces.map { $0.id } == [9, 8])
                precondition(spaces.map { $0.isCurrent } == [false, true])
            }
            check([2, NSNumber(value: UInt32.max)], 1) {
                precondition(service.windowIDs(on: 8) == [2, UInt32.max])
            }
            check([8, NSNumber(value: UInt64.max)], 1) {
                precondition(service.spaceIDs(for: 2) == [8, UInt64.max])
            }
        }
        print("SkyLightServiceTests passed", released, "arrays released")
    }
}
