/// Frame numbers written as timecodes, for the burn-in report.
public enum Timecode {
    /// A frame number as `HH:MM:SS:FF`, counting from the start of the video.
    ///
    /// The frame rate is rounded to a whole number of frames a second, so 23.976 counts as 24.
    /// A rate that rounds to nothing, as when a video does not say what its rate is, counts as 1.
    public static func string(frame: Int, frameRate: Double) -> String {
        let rate = max(1, BurnInPythonRules.round(frameRate))
        let seconds = BurnInPythonRules.floorDivide(frame, rate)
        let parts = [
            BurnInPythonRules.floorDivide(seconds, 3600),
            BurnInPythonRules.floorRemainder(BurnInPythonRules.floorDivide(seconds, 60), 60),
            BurnInPythonRules.floorRemainder(seconds, 60),
            BurnInPythonRules.floorRemainder(frame, rate),
        ]
        return parts.map { (0..<10).contains($0) ? "0\($0)" : "\($0)" }.joined(separator: ":")
    }
}
