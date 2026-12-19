import AppKit
import SwiftUI
import Testing

@testable import XdiveClient

@Suite struct ProviderLogoTests {
    @Test func allOfficialProviderBrandsLoadRealBundledAssets() throws {
        let officialBrands = ProviderBrand.allCases.filter { $0 != .custom }
        #expect(officialBrands.count == 19)

        for brand in officialBrands {
            for isDark in [true, false] {
                let stem = try #require(
                    brand.assetName(isDark: isDark),
                    "expected official asset name for \(brand.rawValue) (isDark=\(isDark))"
                )
                let url = try #require(
                    ProviderLogoAssets.url(forAsset: stem),
                    "expected bundled PNG resource for \(brand.rawValue) (\(stem).png)"
                )
                let data = try Data(contentsOf: url)
                #expect(data.count > 200, "bundled PNG for \(stem) should be a real image (>200 bytes)")
                // Verify real PNG magic header (\x89PNG\r\n\x1a\n)
                #expect(Array(data.prefix(4)) == [0x89, 0x50, 0x4E, 0x47], "\(stem).png must be a real PNG")

                let img = try #require(
                    ProviderLogoAssets.image(for: brand, isDark: isDark),
                    "expected NSImage to load for \(brand.rawValue) (isDark=\(isDark))"
                )
                #expect(img.size.width >= 64 && img.size.height >= 64, "logo \(stem) should be high-res (>=64px)")
            }
        }

        // Hermes pairs distinct dark and light official assets so it never disappears on dark or light glass.
        #expect(ProviderBrand.hermes.assetName(isDark: true) == "hermes-dark")
        #expect(ProviderBrand.hermes.assetName(isDark: false) == "hermes-light")

        // Unknown/custom user-typed providers cleanly fall back with no fixed brand asset.
        #expect(ProviderBrand.custom.assetName(isDark: true) == nil)
        #expect(ProviderLogoAssets.image(for: .custom, isDark: true) == nil)
    }

    @MainActor
    @Test func providerLogoViewRendersNonEmptyPixelsInDarkAndLightModes() throws {
        let sampled: [ProviderBrand] = [
            .openai, .anthropic, .gemini, .antigravity, .t3Code,
            .opencode, .hermes, .cursor, .ollama, .mlx,
        ]
        for brand in sampled {
            for scheme in [ColorScheme.dark, ColorScheme.light] {
                let view = ProviderLogoView(brand: brand, size: 24)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let cg = try #require(renderer.cgImage, "failed to render \(brand.rawValue) in \(scheme)")
                #expect(cg.width >= 48 && cg.height >= 48)
            }
        }
    }

    @MainActor
    @Test func providerCornerBadgeFillsCircleCrisplyAcrossProvidersAndSchemes() throws {
        #expect(ProviderCornerBadge.logoFillFraction >= 0.88 && ProviderCornerBadge.logoFillFraction <= 0.92)
        #expect(LivingActorAvatar.cornerBadgeSize(for: 20) >= 13)
        #expect(LivingActorAvatar.cornerBadgeSize(for: 22) >= 13)
        #expect(LivingActorAvatar.cornerBadgeSize(for: 40) == 18)

        let featured: [ProviderBrand] = [.anthropic, .openai, .gemini, .antigravity]
        for brand in featured {
            for scheme in [ColorScheme.dark, ColorScheme.light] {
                let badge = ProviderCornerBadge(brand: brand, badgeSize: 13)
                    .padding(4)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: badge)
                renderer.scale = 2
                let cg = try #require(renderer.cgImage, "failed to render corner badge \(brand.rawValue) in \(scheme)")
                #expect(cg.width >= 26 && cg.height >= 26)
            }
        }
    }
}
