import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Cuts a receipt out of a photo and straightens it, like the document scanner does.
///
/// Only the result is kept, so when in doubt the photo stays as it is: if no outline is
/// clearly found, if the receipt already fills the photo, or if text or a barcode outside the
/// outline may belong to the receipt. A logo or handwriting outside it can't be recognized.
public struct ReceiptCropper: Sendable {
    /// The least confidence in an outline to act on it.
    private static let minimumConfidence: Float = 0.6
    /// The share of the photo an outline may cover. Below it's something small on the table;
    /// above it there is nothing worth cutting off.
    private static let area = 0.03...0.85

    public init() {}

    /// The receipt in `photo`, upright and without its surroundings, or `photo` itself.
    public func crop(_ photo: CGImage) async -> CGImage {
        let size = CGSize(width: photo.width, height: photo.height)
        guard let document = try? await DetectDocumentSegmentationRequest().perform(on: photo),
              document.confidence >= Self.minimumConfidence else { return photo }
        let outline = Outline(document, in: size)
        guard outline.isPlausible, Self.area.contains(outline.area / (size.width * size.height)) else { return photo }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        guard let observations = try? await request.perform(on: photo),
              let barcodes = try? await DetectBarcodesRequest().perform(on: photo).map({ Outline($0, in: size) })
        else { return photo }
        let text = observations
            // The grain of a table is sometimes read as a letter.
            .filter { ($0.topCandidates(1).first?.string.filter { $0.isLetter || $0.isNumber }.count ?? 0) > 1 }
            .map { Outline($0, in: size) }
        // Only the receipt's own text tells which way up it is.
        return outline.turned(toRead: text.filter { outline.contains($0.center) })
            .expanded(toInclude: text, barcodes: barcodes, in: size)?
            .cut(from: photo) ?? photo
    }

    /// Four corners in pixels, with the origin at the bottom left of the photo.
    struct Outline: Equatable, Sendable {
        var topLeft: CGPoint
        var topRight: CGPoint
        var bottomRight: CGPoint
        var bottomLeft: CGPoint

        /// Clockwise from the top left.
        var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

        var area: Double {
            let c = corners
            return abs((0..<4).reduce(0) { $0 + c[$1].x * c[($1 + 1) % 4].y - c[($1 + 1) % 4].x * c[$1].y }) / 2
        }

        var center: CGPoint {
            CGPoint(x: corners.reduce(0) { $0 + $1.x } / 4, y: corners.reduce(0) { $0 + $1.y } / 4)
        }

        /// Whether this can be a rectangle seen at an angle. An outline around two things
        /// lying next to each other usually can't.
        var isPlausible: Bool {
            let c = corners
            let sides = (0..<4).map { hypot(c[($0 + 1) % 4].x - c[$0].x, c[($0 + 1) % 4].y - c[$0].y) }
            guard let shortest = sides.min(), shortest > 0 else { return false }
            let ratios = [sides[0] / sides[2], sides[1] / sides[3]]
            guard ratios.allSatisfy({ (0.4...2.5).contains($0) }) else { return false }
            return (0..<4).allSatisfy { i in
                let before = c[(i + 3) % 4], after = c[(i + 1) % 4]
                let dot = (before.x - c[i].x) * (after.x - c[i].x) + (before.y - c[i].y) * (after.y - c[i].y)
                // Between 60° and 120°. Even a receipt photographed at 55° stays within 76–103°.
                return abs(dot / (sides[(i + 3) % 4] * sides[i])) < 0.5
            }
        }

        /// This outline, whose top is the receipt's top, with every edge moved out by a margin
        /// and further to take in text and barcodes that belong to the receipt: what crosses an
        /// edge, since on crumpled paper the outline can run through the print, and lines above
        /// or below, since it can stop at a printed header or at something lying across.
        ///
        /// Nil if an edge would have to move too far for that, or if there is so much elsewhere
        /// in the photo that the outline may be around the wrong thing.
        func expanded(toInclude text: [Outline], barcodes: [Outline] = [], in size: CGSize) -> Outline? {
            let margin = 0.01 * max(size.width, size.height)
            let limit = 0.15 * max(size.width, size.height)
            var offsets = [Double](repeating: margin, count: 4)
            var remaining = text + barcodes
            // Taking in one piece of a line can bring the next piece within reach.
            while let i = remaining.firstIndex(where: {
                $0.crosses(self, movedOutBy: offsets) || isAboveOrBelow($0, offsets: offsets)
            }) {
                let piece = remaining.remove(at: i)
                for edge in 0..<4 {
                    let farthest = piece.corners.map { distance(of: $0, outsideEdge: edge) }.max() ?? 0
                    offsets[edge] = max(offsets[edge], farthest + margin)
                }
                if offsets.contains(where: { $0 > limit }) { return nil }
            }
            guard !remaining.contains(where: barcodes.contains) else { return nil }
            // Level with the receipt's own text: perhaps its price column.
            let inside = text.filter { contains($0.center) }
            let level = remaining.count { piece in inside.contains { isLevel(piece, with: $0) } }
            guard level < 3 else { return nil }
            // A word or two on the table is fine.
            guard remaining.count < 3 || Double(remaining.count) <= 0.2 * Double(text.count) else { return nil }
            return movedOut(by: offsets)
        }

        func contains(_ point: CGPoint) -> Bool {
            (0..<4).allSatisfy { distance(of: point, outsideEdge: $0) <= 0 }
        }

        private func isLevel(_ a: Outline, with b: Outline) -> Bool {
            let height = hypot(b.topLeft.x - b.bottomLeft.x, b.topLeft.y - b.bottomLeft.y)
            return abs(distance(of: a.center, outsideEdge: 0) - distance(of: b.center, outsideEdge: 0)) < height / 2
        }

        /// Whether the middle of `piece` is between the left and right edges, at any height.
        private func isAboveOrBelow(_ piece: Outline, offsets: [Double]) -> Bool {
            [1, 3].allSatisfy { distance(of: piece.center, outsideEdge: $0) <= offsets[$0] }
        }

        /// Whether the middle line of this piece of text is partly within `outline`.
        private func crosses(_ outline: Outline, movedOutBy offsets: [Double]) -> Bool {
            let start = CGPoint(x: (topLeft.x + bottomLeft.x) / 2, y: (topLeft.y + bottomLeft.y) / 2)
            let end = CGPoint(x: (topRight.x + bottomRight.x) / 2, y: (topRight.y + bottomRight.y) / 2)
            return stride(from: 0.0, through: 1, by: 0.05).contains { t in
                let point = CGPoint(x: start.x + t * (end.x - start.x), y: start.y + t * (end.y - start.y))
                return (0..<4).allSatisfy { outline.distance(of: point, outsideEdge: $0) <= offsets[$0] }
            }
        }

        /// The unit vector pointing out of the edge from corner `edge` to the next one.
        private func outward(_ edge: Int) -> CGVector {
            let a = corners[edge], b = corners[(edge + 1) % 4]
            let length = max(hypot(b.x - a.x, b.y - a.y), .leastNonzeroMagnitude)
            // To the left of the direction of travel, since the corners go clockwise.
            return CGVector(dx: -(b.y - a.y) / length, dy: (b.x - a.x) / length)
        }

        /// How far `point` is outside an edge; negative inside.
        private func distance(of point: CGPoint, outsideEdge edge: Int) -> Double {
            let a = corners[edge], out = outward(edge)
            return (point.x - a.x) * out.dx + (point.y - a.y) * out.dy
        }

        private func movedOut(by offsets: [Double]) -> Outline? {
            /// Where the moved edges before and after a corner meet.
            func corner(_ i: Int) -> CGPoint? {
                let before = (i + 3) % 4
                let m = outward(before), n = outward(i)
                let determinant = m.dx * n.dy - m.dy * n.dx
                guard abs(determinant) > 0.1 else { return nil }
                let c = corners[i]
                return CGPoint(x: c.x + (offsets[before] * n.dy - offsets[i] * m.dy) / determinant,
                               y: c.y + (offsets[i] * m.dx - offsets[before] * n.dx) / determinant)
            }
            guard let a = corner(0), let b = corner(1), let c = corner(2), let d = corner(3) else { return nil }
            return Outline(topLeft: a, topRight: b, bottomRight: c, bottomLeft: d)
        }

        /// The same outline, with the corner where most of the text starts as its top left: a
        /// photo taken pointing straight down is often stored sideways.
        func turned(toRead text: [Outline]) -> Outline {
            let direction = text.reduce(CGVector.zero) {
                CGVector(dx: $0.dx + $1.topRight.x - $1.topLeft.x, dy: $0.dy + $1.topRight.y - $1.topLeft.y)
            }
            let c = corners
            /// How well the edge from corner `i` runs in the reading direction.
            func fit(_ i: Int) -> Double {
                let a = c[i], b = c[(i + 1) % 4]
                let length = max(hypot(b.x - a.x, b.y - a.y), .leastNonzeroMagnitude)
                return ((b.x - a.x) * direction.dx + (b.y - a.y) * direction.dy) / length
            }
            guard let top = (0..<4).max(by: { fit($0) < fit($1) }), fit(top) > 0 else { return self }
            return Outline(topLeft: c[top], topRight: c[(top + 1) % 4],
                           bottomRight: c[(top + 2) % 4], bottomLeft: c[(top + 3) % 4])
        }

        /// The part of `photo` inside, as a rectangle; white where it reaches past the photo.
        func cut(from photo: CGImage) -> CGImage? {
            let filter = CIFilter.perspectiveCorrection()
            filter.inputImage = CIImage(cgImage: photo).composited(over: CIImage(color: .white))
            filter.topLeft = topLeft
            filter.topRight = topRight
            filter.bottomRight = bottomRight
            filter.bottomLeft = bottomLeft
            guard let output = filter.outputImage, !output.extent.isInfinite, !output.extent.isEmpty else { return nil }
            // A steep angle can stretch the result well beyond the photo's own size.
            let scale = min(1, Double(max(photo.width, photo.height)) / max(output.extent.width, output.extent.height))
            let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return CIContext().createCGImage(scaled, from: scaled.extent.integral)
        }
    }
}

private extension ReceiptCropper.Outline {
    init(_ shape: some QuadrilateralProviding, in size: CGSize) {
        self.init(topLeft: shape.topLeft.toImageCoordinates(size), topRight: shape.topRight.toImageCoordinates(size),
                  bottomRight: shape.bottomRight.toImageCoordinates(size),
                  bottomLeft: shape.bottomLeft.toImageCoordinates(size))
    }
}
