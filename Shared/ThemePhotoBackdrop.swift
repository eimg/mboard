import ImageIO
import UIKit

extension ThemePhoto {
    static func thumbnail(at url: URL, maxPixels: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                       kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// Imported JPEGs already have their orientation applied. Crop the lazy
    /// source first, then draw into independent storage so the layer never
    /// retains the source through a CGImage subimage.
    func backdrop(at url: URL, pixels: CGSize) -> CGImage? {
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard pixels.width > 0, pixels.height > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = metadata[kCGImagePropertyPixelWidth] as? Int,
              let sourceHeight = metadata[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let size = CGSize(width: sourceWidth, height: sourceHeight)
        // JPEG decoders can skip pixels directly when both axes have spare detail.
        if let factor = [8, 4, 2].first(where: {
            size.width >= pixels.width * CGFloat($0) && size.height >= pixels.height * CGFloat($0)
        }) {
            options[kCGImageSourceSubsampleFactor] = factor
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else { return nil }
        let unitRect = crop(image: size, viewport: pixels)
        let rect = unitRect.applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
        let enclosing = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let cropped = image.cropping(to: enclosing) else { return nil }
        let width = Int(ceil(min(pixels.width, unitRect.width * size.width)))
        let height = Int(ceil(min(pixels.height, unitRect.height * size.height)))
        let rgb = image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        guard let space = rgb,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // CGImage crops in whole pixels from the top left. Keep fractional
        // framing by drawing the enclosing pixels in Quartz's bottom-up space.
        let scaleX = CGFloat(width) / rect.width, scaleY = CGFloat(height) / rect.height
        let drawRect = CGRect(x: (enclosing.minX - rect.minX) * scaleX,
                              y: (rect.maxY - enclosing.maxY) * scaleY,
                              width: CGFloat(cropped.width) * scaleX,
                              height: CGFloat(cropped.height) * scaleY)
        context.interpolationQuality = .high
        context.draw(cropped, in: drawRect)
        return context.makeImage()
    }

    func drawSwatch(in bounds: CGRect) -> Bool {
        guard let file, let cg = Self.thumbnail(at: file, maxPixels: 128) else { return false }
        let image = UIImage(cgImage: cg)
        let rect = crop(image: image.size, viewport: bounds.size)
        let width = bounds.width / rect.width, height = bounds.height / rect.height
        image.draw(in: CGRect(x: -rect.minX * width, y: -rect.minY * height, width: width, height: height))
        return true
    }
}

final class ThemePhotoBackdrop: UIView {
    enum Coverage { case belowToolbar, includingToolbar, translationPreview }

    private let shade = UIView()
    private let toolbarShade = UIView()
    private var photo: ThemePhoto?
    private var draftImage: UIImage?
    private var requestedPixels = CGSize.zero
    private var render: BlockOperation?

    // Only one JPEG decode at a time, including across rapid theme changes.
    private static let renderer: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    deinit { render?.cancel() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        shade.frame = bounds
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(shade)
        toolbarShade.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toolbarShade)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func constrainToolbarShade(bottom: NSLayoutYAxisAnchor, offset: CGFloat = 0) {
        NSLayoutConstraint.activate([
            toolbarShade.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarShade.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbarShade.topAnchor.constraint(equalTo: topAnchor),
            toolbarShade.bottomAnchor.constraint(equalTo: bottom, constant: offset)
        ])
    }

    func display(_ theme: KeyboardTheme, draftImage: UIImage? = nil, coverage: Coverage = .belowToolbar) {
        let custom: CustomColorTheme?
        if case .custom(let value) = theme { custom = value } else { custom = nil }
        let next = custom?.photo
        if photo != next || self.draftImage !== draftImage {
            render?.cancel()
            render = nil
            requestedPixels = .zero
            self.draftImage = draftImage
            photo = next
            layer.contents = draftImage?.cgImage
            layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        backgroundColor = theme.palette.canvas
        if coverage == .translationPreview, let custom {
            // Keep text legible over local highlights and shadows in a photo,
            // and keep text links distinct from saturated custom colors.
            let light = theme.toolbarStyle == .light
            let opacity: CGFloat = custom.photo == nil ? 0.25 : 0.68
            shade.backgroundColor = (light ? UIColor.white : .black).withAlphaComponent(opacity)
        } else {
            shade.backgroundColor = custom?.photoShade ?? .clear
        }
        toolbarShade.backgroundColor = coverage == .includingToolbar ? theme.toolbarShade : .clear
        // Below a native toolbar the first row sits close to the top edge.
        let radius: CGFloat = coverage == .belowToolbar ? 12 : 20
        if #available(iOS 26.0, *) {
            let top: UICornerRadius = coverage == .belowToolbar ? .fixed(radius) : .containerConcentric(minimum: radius)
            cornerConfiguration = .uniformEdges(topRadius: top, bottomRadius: 0)
        } else {
            layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            layer.cornerRadius = radius
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let photo, !bounds.isEmpty else { return }
        if let draftImage {
            layer.contentsRect = photo.crop(image: draftImage.size, viewport: bounds.size)
            return
        }
        let scale = traitCollection.displayScale
        let pixels = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
        guard pixels != requestedPixels, let file = photo.file else { return }
        requestedPixels = pixels
        render?.cancel()
        let operation = BlockOperation()
        render = operation
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let image = autoreleasepool { photo.backdrop(at: file, pixels: pixels) }
            guard !operation.isCancelled else { return }
            OperationQueue.main.addOperation { [weak self] in
                guard let self, self.render === operation else { return }
                self.layer.contents = image
                self.render = nil
            }
        }
        Self.renderer.addOperation(operation)
    }
}
