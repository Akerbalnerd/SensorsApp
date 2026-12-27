import Foundation

/// One moment from a depth camera.
struct CameraFrame: Sendable {
    var depth: RawDepthFrame
    /// Seconds on the camera's clock.
    var time: TimeInterval
    /// The camera's place in a world with y up, from ARKit. Nil if the camera gives none.
    var worldPose: Pose?
    /// Device rotation rates measured since the previous delivered frame, in camera axes.
    var rotation: Pose?
    /// How to turn the first frame so that y points up.
    var startPose = Pose()
}

enum CameraProblem: Error {
    case noDepthSensor
    case noPermission
    case failed(String)

    var message: String {
        switch self {
        case .noDepthSensor: "This iPhone doesn't have that depth sensor."
        case .noPermission: "Camera access is off for this app in Settings."
        case .failed(let reason): reason
        }
    }
}

/// A source of depth frames. Frames arrive on a background queue, and only while `wantsFrame` returns true.
protocol DepthCamera: AnyObject, Sendable {
    func start(
        wantsFrame: @escaping @Sendable () -> Bool,
        onFrame: @escaping @Sendable (CameraFrame) -> Void,
        onProblem: @escaping @Sendable (CameraProblem) -> Void
    )
    func stop()
}
