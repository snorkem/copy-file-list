/// Text recognition, as the burn-in rules use it.
///
/// The three calls are those of the Python tool's `OCREngine`, so the rules can be tested with a
/// pretend reader and run with a real one.
public protocol TextReader: Sendable {
    /// Gets the reader ready, so that the wait for it does not fall on the first frame read.
    ///
    /// A reader that needs no getting ready can leave this out.
    func prepare() throws

    /// Finds the lines of text in a small image, such as one burn-in box.
    ///
    /// - Returns: The bounds of each line, in the image's own pixels, top to bottom.
    func findLines(in image: FrameImage) throws -> [PixelRect]

    /// Reads an image that holds a single line of text.
    ///
    /// - Returns: The text, and how sure the reader is of it from 0 to 1. Empty text when nothing can be read.
    func readLine(in image: FrameImage) throws -> (text: String, confidence: Double)

    /// Finds and reads all the text in a whole frame.
    func findText(in image: FrameImage) throws -> [TextLine]
}

extension TextReader {
    public func prepare() throws {}
}
