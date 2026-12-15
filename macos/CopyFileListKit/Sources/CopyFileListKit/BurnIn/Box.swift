/// Where a burned-in name sits in the frame, as fractions of the frame's width and height.
///
/// `x` and `y` are the left and top edges, measured from the top left corner of the frame.
public struct Box: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
