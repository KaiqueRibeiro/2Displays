import Foundation

/// Y′CbCr to R′G′B′, as the receiver's shader does it. The values are 0–1 code values (8-bit
/// code / 255), still gamma encoded: the shader writes them as they are into a layer marked sRGB.
///
/// The constants come from here into the shader, so the unit tests check what the GPU uses.
public struct YCbCrConversion: Equatable, Sendable {
    /// Rows of the 3×3 matrix applied to (Y′, Cb, Cr) after subtracting `offset`.
    public var red: SIMD3<Float>
    public var green: SIMD3<Float>
    public var blue: SIMD3<Float>
    public var offset: SIMD3<Float>

    /// BT.709 in video range: Y′ from 16 to 235, Cb and Cr from 16 to 240 around 128.
    /// The format of the decoder's NV12 ('420v') and of the capture.
    public static let bt709VideoRange = make(kr: 0.2126, kb: 0.0722, lumaLow: 16, lumaHigh: 235, chromaLow: 16, chromaHigh: 240)

    /// The matrix for luma weights `kr` and `kb` and the code ranges, in 8-bit codes.
    public static func make(kr: Float, kb: Float, lumaLow: Float, lumaHigh: Float, chromaLow: Float, chromaHigh: Float) -> YCbCrConversion {
        let kg = 1 - kr - kb
        let lumaScale = 255 / (lumaHigh - lumaLow)
        let chromaScale = 255 / (chromaHigh - chromaLow)
        // R′ = Y + 2(1−Kr)·Cr; B′ = Y + 2(1−Kb)·Cb; G′ = (Y − Kr·R′ − Kb·B′) / Kg.
        let crToRed = 2 * (1 - kr)
        let cbToBlue = 2 * (1 - kb)
        let cbToGreen = -cbToBlue * kb / kg
        let crToGreen = -crToRed * kr / kg
        return YCbCrConversion(
            red: SIMD3(lumaScale, 0, crToRed * chromaScale),
            green: SIMD3(lumaScale, cbToGreen * chromaScale, crToGreen * chromaScale),
            blue: SIMD3(lumaScale, cbToBlue * chromaScale, 0),
            offset: SIMD3(lumaLow / 255, 128 / 255, 128 / 255)
        )
    }

    /// R′G′B′ (0–1, clamped) from 8-bit codes, the same arithmetic as the shader.
    public func rgb(y: Float, cb: Float, cr: Float) -> SIMD3<Float> {
        let value = SIMD3(y / 255, cb / 255, cr / 255) - offset
        let rgb = SIMD3((red * value).sum(), (green * value).sum(), (blue * value).sum())
        return rgb.clamped(lowerBound: .zero, upperBound: .one)
    }

    /// The uniform buffer of the shader: four float4 (the three rows and the offset).
    public var shaderUniforms: [SIMD4<Float>] {
        [SIMD4(red, 0), SIMD4(green, 0), SIMD4(blue, 0), SIMD4(offset, 0)]
    }
}
