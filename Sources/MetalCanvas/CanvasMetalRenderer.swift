import EditorCore
import EditorInteraction
import AppKit
import CoreText
import Foundation
import MetalKit
import MetalPerformanceShaders

@MainActor
final class CanvasMetalRenderer {
    // Verbose geometry/effect traces are opt-in. Printing complete draw-plan
    // summaries for a large imported page can block the process through the
    // Xcode console and masquerade as a rendering or scene-tree stall.
    private static let verboseTraceEnabled = ProcessInfo.processInfo.arguments.contains("-LarkDrawVerboseMetalTrace")
        || ProcessInfo.processInfo.environment["LARKDRAW_VERBOSE_METAL_TRACE"] == "1"

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position [[attribute(0)]];
        float4 color [[attribute(1)]];
        float coordinateSpace [[attribute(2)]];
        float2 transformRow0 [[attribute(3)]];
        float2 transformRow1 [[attribute(4)]];
        float2 transformTranslation [[attribute(5)]];
    };

    struct Uniforms {
        float2 viewportSize;
        float2 cameraOrigin;
        float2 cameraScale;
        float2 backdropSourceOrigin;
        float2 backdropSourceSize;
    };

    struct VertexOut {
        float4 position [[position]];
        float4 color;
        float2 documentPosition;
    };

    vertex VertexOut canvasVertexShader(
        const device VertexIn *vertices [[buffer(0)]],
        const device Uniforms &uniforms [[buffer(1)]],
        uint vertexID [[vertex_id]]
    ) {
        VertexOut out;
        float2 position = vertices[vertexID].position;
        float2 documentPosition = position;
        if (vertices[vertexID].coordinateSpace < 0.5) {
            documentPosition = float2(
                dot(vertices[vertexID].transformRow0, position) + vertices[vertexID].transformTranslation.x,
                dot(vertices[vertexID].transformRow1, position) + vertices[vertexID].transformTranslation.y
            );
            position = (documentPosition - uniforms.cameraOrigin) * uniforms.cameraScale;
        } else if (vertices[vertexID].coordinateSpace > 1.5) {
            position *= uniforms.viewportSize;
        }
        float2 viewportSize = max(uniforms.viewportSize, float2(1.0, 1.0));
        float2 clip = float2(
            (position.x / viewportSize.x) * 2.0 - 1.0,
            1.0 - (position.y / viewportSize.y) * 2.0
        );
        out.position = float4(clip, 0.0, 1.0);
        out.documentPosition = documentPosition;
        out.color = vertices[vertexID].color;
        return out;
    }

    fragment float4 canvasFragmentShader(VertexOut in [[stage_in]]) {
        return in.color;
    }

    struct RadialGradientUniforms {
        float2 boundsOrigin;
        float2 boundsSize;
        float2 gradientFrom;
        float2 gradientTo;
        float ellipseLength;
        float opacity;
        uint stopCount;
        uint padding;
        float4 stopPositions;
        float4 stopColor0;
        float4 stopColor1;
        float4 stopColor2;
        float4 stopColor3;
    };

    float4 radialStopColor(constant RadialGradientUniforms &uniforms, uint index) {
        switch (index) {
        case 0: return uniforms.stopColor0;
        case 1: return uniforms.stopColor1;
        case 2: return uniforms.stopColor2;
        default: return uniforms.stopColor3;
        }
    }

    float radialStopPosition(constant RadialGradientUniforms &uniforms, uint index) {
        return uniforms.stopPositions[index];
    }

    fragment float4 canvasRadialGradientFragmentShader(
        VertexOut in [[stage_in]],
        constant RadialGradientUniforms &uniforms [[buffer(0)]]
    ) {
        float2 safeSize = max(uniforms.boundsSize, float2(0.0001));
        float2 local = (in.documentPosition - uniforms.boundsOrigin) / safeSize;
        float2 axis = (uniforms.gradientTo - uniforms.gradientFrom) * safeSize;
        float majorLength = max(length(axis), 0.0001);
        float2 majorAxis = axis / majorLength;
        float2 minorAxis = float2(-majorAxis.y, majorAxis.x);
        float2 delta = (local - uniforms.gradientFrom) * safeSize;
        float major = dot(delta, majorAxis) / majorLength;
        float minorLength = max(majorLength * uniforms.ellipseLength, 0.0001);
        float minor = dot(delta, minorAxis) / minorLength;
        float position = clamp(length(float2(major, minor)), 0.0, 1.0);

        uint count = min(max(uniforms.stopCount, 1u), 4u);
        float4 color = radialStopColor(uniforms, 0);
        if (count > 1u) {
            for (uint index = 0; index + 1u < count; index++) {
                float left = radialStopPosition(uniforms, index);
                float right = radialStopPosition(uniforms, index + 1u);
                float4 a = radialStopColor(uniforms, index);
                float4 b = radialStopColor(uniforms, index + 1u);
                float interval = max(right - left, 0.0001);
                if (position >= left && position <= right) {
                    color = mix(a, b, clamp((position - left) / interval, 0.0, 1.0));
                }
                if (position >= right) {
                    color = b;
                }
            }
        }
        color.a = clamp(color.a * uniforms.opacity, 0.0, 1.0);
        // The multiply blend state uses destinationColor as the source RGB
        // factor.  It therefore consumes premultiplied source colors (the
        // same convention used by the texture/shadow paths).  Apply that
        // convention after the fill opacity has been folded into alpha.
        if (uniforms.padding > 0u) {
            color.rgb *= color.a;
        }
        return color;
    }

    fragment float4 canvasLinearGradientFragmentShader(
        VertexOut in [[stage_in]],
        constant RadialGradientUniforms &uniforms [[buffer(0)]]
    ) {
        float2 safeSize = max(uniforms.boundsSize, float2(0.0001));
        float2 local = (in.documentPosition - uniforms.boundsOrigin) / safeSize;
        float2 axis = uniforms.gradientTo - uniforms.gradientFrom;
        float axisLengthSquared = max(dot(axis, axis), 0.000001);
        float position = clamp(dot(local - uniforms.gradientFrom, axis) / axisLengthSquared, 0.0, 1.0);

        uint count = min(max(uniforms.stopCount, 1u), 4u);
        float4 color = radialStopColor(uniforms, 0);
        if (count > 1u) {
            for (uint index = 0; index + 1u < count; index++) {
                float left = radialStopPosition(uniforms, index);
                float right = radialStopPosition(uniforms, index + 1u);
                float4 a = radialStopColor(uniforms, index);
                float4 b = radialStopColor(uniforms, index + 1u);
                float interval = max(right - left, 0.0001);
                if (position >= left && position <= right) {
                    color = mix(a, b, clamp((position - left) / interval, 0.0, 1.0));
                }
                if (position >= right) {
                    color = b;
                }
            }
        }
        color.a = clamp(color.a * uniforms.opacity, 0.0, 1.0);
        if (uniforms.padding > 0u) {
            color.rgb *= color.a;
        }
        return color;
    }

    struct GridVertexOut {
        float4 position [[position]];
        float2 pixelPosition;
        float2 documentPosition;
    };

    vertex GridVertexOut canvasGridVertexShader(
        const device VertexIn *vertices [[buffer(0)]],
        const device Uniforms &uniforms [[buffer(1)]],
        uint vertexID [[vertex_id]]
    ) {
        GridVertexOut out;
        float2 pixelPosition = vertices[vertexID].position * uniforms.viewportSize;
        float2 viewportSize = max(uniforms.viewportSize, float2(1.0, 1.0));
        float2 clip = float2(
            (pixelPosition.x / viewportSize.x) * 2.0 - 1.0,
            1.0 - (pixelPosition.y / viewportSize.y) * 2.0
        );
        out.position = float4(clip, 0.0, 1.0);
        out.pixelPosition = pixelPosition;
        out.documentPosition = uniforms.cameraOrigin + pixelPosition / max(uniforms.cameraScale, float2(0.0001));
        return out;
    }

    fragment float4 canvasGridFragmentShader(GridVertexOut in [[stage_in]]) {
        constexpr float spacing = 40.0;
        float2 distanceToLine = abs(fract(in.documentPosition / spacing + 0.5) - 0.5) * spacing;
        float distanceToNearestLine = min(distanceToLine.x, distanceToLine.y);
        float pixelWidth = max(fwidth(distanceToNearestLine), 0.5);
        float alpha = 0.18 * (1.0 - smoothstep(0.5, 0.5 + pixelWidth, distanceToNearestLine));
        return float4(float3(0.24), alpha);
    }

    struct TextureVertexIn {
        float2 position [[attribute(0)]];
        float2 texCoord [[attribute(1)]];
        float4 tint [[attribute(2)]];
        float coordinateSpace [[attribute(3)]];
        float2 transformRow0 [[attribute(4)]];
        float2 transformRow1 [[attribute(5)]];
        float2 transformTranslation [[attribute(6)]];
    };

    struct TextureVertexOut {
        float4 position [[position]];
        float2 texCoord;
        float4 tint;
        float2 documentPosition;
    };

    struct TextureUniforms {
        float brightness;
        float contrast;
        float saturation;
        float exposure;
        float temperature;
        float tint;
        float alphaMask;
        float premultipliedAlpha;
        float backdropMode;
        float backdropOpacity;
        float backdropBrightness;
        float backdropSaturation;
        float backdropDistortion;
        float backdropDepth;
        float backdropChromaticAberration;
        float backdropSpecularHighlights;
        float backdropPadding;
        float2 backdropSourceOrigin;
        float2 backdropSourceSize;
        float2 backdropFillOrigin;
        float2 backdropFillSize;
        float2 backdropBlurRadius;
        uint backdropFillCount;
        uint backdropPadding0;
        uint backdropPadding1;
        uint backdropPadding2;
        float4 backdropFill0Start;
        float4 backdropFill0End;
        float2 backdropFill0From;
        float2 backdropFill0To;
        float4 backdropFill1Start;
        float4 backdropFill1End;
        float2 backdropFill1From;
        float2 backdropFill1To;
        uint backdropFill0BlendMode;
        uint backdropFill1BlendMode;
        uint backdropFill0Kind;
        uint backdropFill1Kind;
        uint imagePatternFillType;
        float imagePatternTileScale;
    };

    struct BackdropFill {
        float4 color;
        float2 gradientFrom;
        float2 gradientTo;
        float4 stopPositions;
        float4 stopColor0;
        float4 stopColor1;
        float4 stopColor2;
        float4 stopColor3;
        uint blendMode;
        uint kind;
        uint stopCount;
        float patternTileScale;
        uint patternFillType;
        uint padding0;
        uint padding1;
    };

    vertex TextureVertexOut canvasTextureVertexShader(
        const device TextureVertexIn *vertices [[buffer(0)]],
        const device Uniforms &uniforms [[buffer(1)]],
        uint vertexID [[vertex_id]]
    ) {
        TextureVertexOut out;
        float2 position = vertices[vertexID].position;
        float2 documentPosition = position;
        if (vertices[vertexID].coordinateSpace < 0.5) {
            documentPosition = float2(
                dot(vertices[vertexID].transformRow0, position) + vertices[vertexID].transformTranslation.x,
                dot(vertices[vertexID].transformRow1, position) + vertices[vertexID].transformTranslation.y
            );
            position = (documentPosition - uniforms.cameraOrigin) * uniforms.cameraScale;
        } else if (vertices[vertexID].coordinateSpace > 1.5) {
            position *= uniforms.viewportSize;
        }
        float2 viewportSize = max(uniforms.viewportSize, float2(1.0, 1.0));
        float2 clip = float2(
            (position.x / viewportSize.x) * 2.0 - 1.0,
            1.0 - (position.y / viewportSize.y) * 2.0
        );
        out.position = float4(clip, 0.0, 1.0);
        out.texCoord = vertices[vertexID].texCoord;
        out.tint = vertices[vertexID].tint;
        out.documentPosition = documentPosition;
        return out;
    }

    struct TextureArguments {
        texture2d<float> sourceTexture [[id(0)]];
        sampler sourceSampler [[id(1)]];
        constant TextureUniforms &textureUniforms [[id(2)]];
        constant BackdropFill *backdropFills [[id(3)]];
        texture2d<float> backdropFillTexture0 [[id(4)]];
        texture2d<float> backdropFillTexture1 [[id(5)]];
        sampler patternSampler [[id(6)]];
    };

    float blendSoftLightChannel(float backdrop, float source) {
        if (source <= 0.5) {
            return backdrop - (1.0 - 2.0 * source) * backdrop * (1.0 - backdrop);
        }
        float d = backdrop <= 0.25
            ? ((16.0 * backdrop - 12.0) * backdrop + 4.0) * backdrop
            : sqrt(backdrop);
        return backdrop + (2.0 * source - 1.0) * (d - backdrop);
    }

    float3 setLum(float3 color, float luminance) {
        float delta = luminance - dot(color, float3(0.3, 0.59, 0.11));
        color += float3(delta);
        float minimum = min(color.r, min(color.g, color.b));
        float maximum = max(color.r, max(color.g, color.b));
        if (minimum < 0.0) {
            color = luminance + ((color - luminance) * luminance / (luminance - minimum));
        }
        if (maximum > 1.0) {
            color = luminance + ((color - luminance) * (1.0 - luminance) / (maximum - luminance));
        }
        return color;
    }

    float3 setSat(float3 color, float saturation) {
        float minimum = min(color.r, min(color.g, color.b));
        float maximum = max(color.r, max(color.g, color.b));
        if (maximum > minimum) {
            color = (color - minimum) * saturation / (maximum - minimum);
        } else {
            color = float3(0.0);
        }
        return color;
    }

    float3 blendBackdrop(float3 backdrop, float3 source, uint mode) {
        switch (mode) {
        case 1: return backdrop * source;
        case 2: return 1.0 - (1.0 - backdrop) * (1.0 - source);
        case 3: return min(backdrop, source);
        case 4: return max(backdrop, source);
        case 5: return max(1.0 - (1.0 - backdrop) / max(source, float3(0.0001)), float3(0.0));
        case 6: return min(backdrop / max(1.0 - source, float3(0.0001)), float3(1.0));
        case 7: return select(2.0 * backdrop * source, 1.0 - 2.0 * (1.0 - backdrop) * (1.0 - source), backdrop >= 0.5);
        case 8: return float3(blendSoftLightChannel(backdrop.r, source.r), blendSoftLightChannel(backdrop.g, source.g), blendSoftLightChannel(backdrop.b, source.b));
        case 9: return select(2.0 * backdrop * source, 1.0 - 2.0 * (1.0 - backdrop) * (1.0 - source), source >= 0.5);
        case 10: return abs(backdrop - source);
        case 11: return backdrop + source - 2.0 * backdrop * source;
        case 12: return setLum(setSat(source, max(source.r, max(source.g, source.b)) - min(source.r, min(source.g, source.b))), dot(backdrop, float3(0.3, 0.59, 0.11)));
        case 13: return setLum(setSat(backdrop, max(source.r, max(source.g, source.b)) - min(source.r, min(source.g, source.b))), dot(backdrop, float3(0.3, 0.59, 0.11)));
        case 14: return setLum(source, dot(backdrop, float3(0.3, 0.59, 0.11)));
        case 15: return setLum(backdrop, dot(source, float3(0.3, 0.59, 0.11)));
        case 16: return max(backdrop + source - 1.0, float3(0.0));
        case 17: return min(backdrop + source, float3(1.0));
        default: return source;
        }
    }

    float4 backdropStopColor(BackdropFill fill, uint index) {
        switch (index) {
        case 0: return fill.stopColor0;
        case 1: return fill.stopColor1;
        case 2: return fill.stopColor2;
        default: return fill.stopColor3;
        }
    }

    float3 linearToSRGB(float3 value) {
        float3 lower = value * 12.92;
        float3 upper = 1.055 * pow(max(value, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
        return select(upper, lower, value <= 0.0031308);
    }

    float3 srgbToLinear(float3 value) {
        float3 lower = value / 12.92;
        float3 upper = pow(max((value + 0.055) / 1.055, float3(0.0)), float3(2.4));
        return select(upper, lower, value <= 0.04045);
    }

    float4 sampleBackdropFill(float2 normalizedPoint, BackdropFill fill) {
        if (fill.kind == 0u || fill.stopCount == 0u) {
            return fill.color;
        }
        float2 from = fill.gradientFrom;
        float2 to = fill.gradientTo;
        float2 axis = to - from;
        float axisLength = max(dot(axis, axis), 0.000001);
        float t = clamp(dot(normalizedPoint - from, axis) / axisLength, 0.0, 1.0);
        uint count = min(fill.stopCount, 4u);
        if (count == 1u) {
            return fill.stopColor0;
        }
        float4 previousColor = backdropStopColor(fill, 0u);
        float previousPosition = fill.stopPositions.x;
        if (t <= previousPosition) {
            return previousColor;
        }
        for (uint index = 1u; index < count; index++) {
            float4 nextColor = backdropStopColor(fill, index);
            float nextPosition = index == 1u
                ? fill.stopPositions.y
                : (index == 2u ? fill.stopPositions.z : fill.stopPositions.w);
            if (t <= nextPosition) {
                float localT = clamp(
                    (t - previousPosition) / max(nextPosition - previousPosition, 0.000001),
                    0.0,
                    1.0
                );
                return mix(previousColor, nextColor, localT);
            }
            previousColor = nextColor;
            previousPosition = nextPosition;
        }
        return previousColor;
    }

    fragment float4 canvasTextureFragmentShader(
        TextureVertexOut in [[stage_in]],
        constant TextureArguments &arguments [[buffer(0)]],
        constant Uniforms &frameUniforms [[buffer(1)]]
    ) {
        constant TextureUniforms &textureUniforms = arguments.textureUniforms;
        texture2d<float> sourceTexture = arguments.sourceTexture;
        sampler sourceSampler = arguments.sourceSampler;
        if (textureUniforms.backdropMode > 0.5) {
            // The source texture is a copy of this frame's full scene color
            // attachment. `[[position]]` is the actual fragment position in
            // that same render target, so this removes every possible
            // document/camera/ICB re-projection mismatch during pan or zoom.
            // The backdrop is therefore sampled directly behind this pixel.
            float2 uv = in.position.xy / max(frameUniforms.viewportSize, float2(1.0));
            // The backdrop lookup is screen-space, but optical distortion
            // belongs to the glass object. Using viewport-centered coordinates
            // here makes the same glass change its distortion as the canvas is
            // panned, which visually moves the backdrop in the opposite
            // direction. `texCoord` is the cached, object-local coordinate and
            // therefore remains fixed to the component during pan/zoom.
            float2 centered = in.texCoord * 2.0 - 1.0;
            float edge = clamp(dot(centered, centered), 0.0, 1.0);
            float2 distortionOffset = centered * edge
                * (textureUniforms.backdropDistortion * 0.018 + textureUniforms.backdropDepth * 0.008);
            float2 distortedUV = clamp(uv + distortionOffset, float2(0.0), float2(1.0));
            float2 aberrationOffset = centered * textureUniforms.backdropChromaticAberration * 0.006;
            float red = sourceTexture.sample(sourceSampler, clamp(distortedUV + aberrationOffset, float2(0.0), float2(1.0))).r;
            float green = sourceTexture.sample(sourceSampler, distortedUV).g;
            float blue = sourceTexture.sample(sourceSampler, clamp(distortedUV - aberrationOffset, float2(0.0), float2(1.0))).b;
            float3 rgb = float3(red, green, blue);
            rgb *= textureUniforms.backdropBrightness;
            float luminance = dot(rgb, float3(0.2126, 0.7152, 0.0722));
            rgb = mix(float3(luminance), rgb, textureUniforms.backdropSaturation);
            if (textureUniforms.backdropSpecularHighlights > 0.5) {
                float highlight = smoothstep(0.35, 0.95, edge);
                rgb += float3(0.16) * highlight * (1.0 - highlight * 0.45);
            }
            // The fast path exposes two fill slots in TextureUniforms. Clamp
            // the imported count to those slots so malformed data can never
            // turn this fragment loop into an unbounded GPU workload.
            uint fillCount = min(textureUniforms.backdropFillCount, 2u);
            for (uint index = 0; index < fillCount; index++) {
                float2 backdropFillSize = max(textureUniforms.backdropFillSize, float2(0.0001));
                float2 normalizedPoint = (in.documentPosition - textureUniforms.backdropFillOrigin) / backdropFillSize;
                BackdropFill fill = arguments.backdropFills[index];
                float4 fillColor;
                if (fill.kind == 2u) {
                    texture2d<float> fillTexture = index == 0
                        ? arguments.backdropFillTexture0
                        : arguments.backdropFillTexture1;
                    float2 imageUV;
                    if (fill.patternFillType == 0u) {
                        // Sketch's Tile pattern mode repeats the source image
                        // at its intrinsic dimensions scaled by tileScale.
                        float2 tileSize = max(
                            float2(fillTexture.get_width(), fillTexture.get_height())
                                * max(fill.patternTileScale, 0.0001),
                            float2(0.0001)
                        );
                        imageUV = normalizedPoint * backdropFillSize / tileSize;
                    } else if (fill.patternFillType == 1u) {
                        // Sketch PatternFillType.Fill preserves the source
                        // aspect ratio and crops the excess, unlike Stretch.
                        float2 imageSize = float2(fillTexture.get_width(), fillTexture.get_height());
                        float2 coverScale = max(
                            backdropFillSize / max(imageSize, float2(0.0001)),
                            float2(0.0001)
                        );
                        float2 fittedSize = imageSize * max(coverScale.x, coverScale.y);
                        float2 localPoint = normalizedPoint * backdropFillSize;
                        imageUV = (localPoint - (backdropFillSize - fittedSize) * 0.5) / fittedSize;
                    } else {
                        imageUV = clamp(normalizedPoint, float2(0.0), float2(1.0));
                    }
                    float4 imageColor = fillTexture.sample(
                        fill.patternFillType == 0u ? arguments.patternSampler : sourceSampler,
                        imageUV
                    );
                    fillColor = float4(imageColor.rgb * fill.color.rgb, imageColor.a * fill.color.a);
                } else {
                    fillColor = sampleBackdropFill(normalizedPoint, fill);
                }
                // A Sketch fill is a paint operation, not a stencil mask.
                // Composite its serialized color over the filtered backdrop
                // in fill order. The alpha remains part of that operation.
                float fillAlpha = clamp(fillColor.a, 0.0, 1.0);
                float3 fillRGB = blendBackdrop(rgb, fillColor.rgb, index == 0
                    ? textureUniforms.backdropFill0BlendMode
                    : textureUniforms.backdropFill1BlendMode);
                rgb = mix(rgb, fillRGB, fillAlpha);
            }
            float outputAlpha = in.tint.a * textureUniforms.backdropOpacity;
            return float4(clamp(rgb, float3(0.0), float3(1.0)), outputAlpha);
        }
        sampler imageSampler = textureUniforms.imagePatternFillType == 0u
            ? arguments.patternSampler
            : sourceSampler;
        float4 sampled = sourceTexture.sample(imageSampler, in.texCoord);
        if (textureUniforms.alphaMask > 0.5) {
            return float4(in.tint.rgb, sampled.a * in.tint.a);
        }

        float3 rgb = sampled.rgb;
        if (textureUniforms.premultipliedAlpha > 0.5 && sampled.a > 0.0001) {
            rgb = clamp(rgb / sampled.a, float3(0.0), float3(1.0));
        }

        rgb *= pow(2.0, textureUniforms.exposure);
        rgb += textureUniforms.brightness;
        rgb = (rgb - 0.5) * max(textureUniforms.contrast, 0.0) + 0.5;

        float luminance = dot(rgb, float3(0.2126, 0.7152, 0.0722));
        rgb = mix(float3(luminance), rgb, max(textureUniforms.saturation, 0.0));

        float temperatureShift = clamp((textureUniforms.temperature - 6500.0) / 6500.0, -1.0, 1.0);
        rgb.r += max(temperatureShift, 0.0) * 0.12;
        rgb.b += max(-temperatureShift, 0.0) * 0.12;
        rgb.g -= abs(temperatureShift) * 0.04;

        float tintShift = clamp(textureUniforms.tint / 100.0, -1.0, 1.0);
        rgb.r += max(tintShift, 0.0) * 0.08;
        rgb.b += max(tintShift, 0.0) * 0.08;
        rgb.g += max(-tintShift, 0.0) * 0.10;

        rgb = clamp(rgb, float3(0.0), float3(1.0));
        if (textureUniforms.imagePatternTileScale < 0.0) {
            // Sketch pattern fills composite their image coverage in the
            // source image's sRGB domain. The main attachment is linear for
            // all other scene operations, so precondition the source RGB to
            // make the fixed-function linear blend encode the same result.
            // This is particularly important for opaque greyscale grain over
            // black: ordinary linear source-over turns it into a grey slab.
            float alpha = clamp(sampled.a * in.tint.a, 0.0, 1.0);
            if (alpha > 0.0001) {
                rgb = srgbToLinear(linearToSRGB(rgb) * alpha) / alpha;
            }
            // The image-fill pipeline uses premultiplied source RGB. Keep
            // this multiplication next to the color-space conversion so the
            // blend state cannot apply the coverage a second time.
            rgb *= alpha;
        }
        return float4(rgb, sampled.a) * float4(in.tint.rgb, in.tint.a);
    }

    struct ShadowUniforms {
        float4 color;
        float2 sampleOffset;
        float mode;
        float premultipliedAlpha;
    };

    struct ShadowArguments {
        texture2d<float> maskTexture [[id(0)]];
        texture2d<float> blurredMaskTexture [[id(1)]];
        sampler shadowSampler [[id(2)]];
        constant ShadowUniforms &uniforms [[id(3)]];
    };

    fragment float4 canvasShadowFragmentShader(
        TextureVertexOut in [[stage_in]],
        constant ShadowArguments &arguments [[buffer(0)]]
    ) {
        // The mask pass writes opaque white coverage. Use its color coverage
        // for both the original and blurred fields; alpha may be treated as
        // premultiplied by an image filter and is not the mask's mathematical
        // field.
        float sourceAlpha = arguments.maskTexture.sample(arguments.shadowSampler, in.texCoord).r;
        // The offset is encoded in the GPU-generated mask before the blur
        // pass. Sampling a shifted UV here would apply the offset twice and
        // clamp the blur at the quad edge, which creates a hard rectangular
        // patch (most visible on the white inner shadow).
        float blurredAlpha = arguments.blurredMaskTexture.sample(arguments.shadowSampler, in.texCoord).r;
        // The outer shadow is composited before the owning shape is drawn.
        // Therefore its coverage is simply the blurred, offset mask. The
        // later shape pass provides the occlusion. Subtracting sourceAlpha
        // here is incorrect: it cuts a hole out of the shadow before the
        // owner can cover it and turns a ring shadow into an artificial halo.
        float alpha = arguments.uniforms.mode < 0.5
            ? blurredAlpha
            // An inner shadow is the source shape clipped by the inverse of
            // the offset blurred coverage. With a positive X/Y offset this
            // places the shadow on the top/left edges, matching Sketch's
            // inset-shadow direction.
            : sourceAlpha * (1.0 - clamp(blurredAlpha, 0.0, 1.0));
        float coverage = clamp(alpha, 0.0, 1.0);
        float outputAlpha = arguments.uniforms.color.a * coverage;
        float3 outputRGB = arguments.uniforms.color.rgb;
        // The Multiply pipeline uses destinationColor as its source RGB
        // factor. Its source must therefore already be premultiplied by
        // alpha; otherwise transparent pixels in the full shadow quad still
        // contribute RGB and tint the entire quad-shaped rectangle.
        if (arguments.uniforms.premultipliedAlpha > 0.5) {
            outputRGB *= outputAlpha;
        }
        return float4(outputRGB, outputAlpha);
    }

    fragment float4 canvasCopyFragmentShader(
        TextureVertexOut in [[stage_in]],
        texture2d<float> sourceTexture [[texture(0)]],
        sampler sourceSampler [[sampler(1)]]
    ) {
        // Scene intermediates store Sketch's sRGB-domain compositing values in
        // a non-sRGB render target. Decode once at the final GPU boundary;
        // the drawable's sRGB attachment performs the matching encode.
        float4 sampled = sourceTexture.sample(sourceSampler, in.texCoord);
        float3 lower = sampled.rgb / 12.92;
        float3 upper = pow(max((sampled.rgb + 0.055) / 1.055, float3(0.0)), float3(2.4));
        float3 linearRGB = select(upper, lower, sampled.rgb <= 0.04045);
        return float4(linearRGB, sampled.a);
    }

    struct BlurUniforms {
        float2 texelStep;
        float radius;
        float padding;
    };

    fragment float4 canvasBlurHorizontalFragmentShader(
        TextureVertexOut in [[stage_in]],
        texture2d<float> sourceTexture [[texture(0)]],
        sampler sourceSampler [[sampler(1)]],
        constant BlurUniforms &uniforms [[buffer(2)]]
    ) {
        constexpr float offsets[3] = { 0.0, 1.3846153846, 3.2307692308 };
        constexpr float weights[3] = { 0.2270270270, 0.3162162162, 0.0702702703 };
        float radiusScale = max(uniforms.radius / 3.2307692308, 0.0);
        float3 color = sourceTexture.sample(sourceSampler, in.texCoord).rgb * weights[0];
        for (int index = 1; index < 3; index++) {
            float2 offset = float2(offsets[index] * radiusScale * uniforms.texelStep.x, 0.0);
            color += sourceTexture.sample(sourceSampler, clamp(in.texCoord + offset, float2(0.0), float2(1.0))).rgb * weights[index];
            color += sourceTexture.sample(sourceSampler, clamp(in.texCoord - offset, float2(0.0), float2(1.0))).rgb * weights[index];
        }
        return float4(color, 1.0);
    }

    fragment float4 canvasBlurVerticalFragmentShader(
        TextureVertexOut in [[stage_in]],
        texture2d<float> sourceTexture [[texture(0)]],
        sampler sourceSampler [[sampler(1)]],
        constant BlurUniforms &uniforms [[buffer(2)]]
    ) {
        constexpr float offsets[3] = { 0.0, 1.3846153846, 3.2307692308 };
        constexpr float weights[3] = { 0.2270270270, 0.3162162162, 0.0702702703 };
        float radiusScale = max(uniforms.radius / 3.2307692308, 0.0);
        float3 color = sourceTexture.sample(sourceSampler, in.texCoord).rgb * weights[0];
        for (int index = 1; index < 3; index++) {
            float2 offset = float2(0.0, offsets[index] * radiusScale * uniforms.texelStep.y);
            color += sourceTexture.sample(sourceSampler, clamp(in.texCoord + offset, float2(0.0), float2(1.0))).rgb * weights[index];
            color += sourceTexture.sample(sourceSampler, clamp(in.texCoord - offset, float2(0.0), float2(1.0))).rgb * weights[index];
        }
        return float4(color, 1.0);
    }
    """

    struct Vertex {
        var position: SIMD2<Float>
        var color: SIMD4<Float>
        var coordinateSpace: Float = 1
        var transformRow0: SIMD2<Float> = SIMD2<Float>(1, 0)
        var transformRow1: SIMD2<Float> = SIMD2<Float>(0, 1)
        var transformTranslation: SIMD2<Float> = .zero
    }

    struct RadialGradientUniforms {
        var boundsOrigin: SIMD2<Float>
        var boundsSize: SIMD2<Float>
        var gradientFrom: SIMD2<Float>
        var gradientTo: SIMD2<Float>
        var ellipseLength: Float
        var opacity: Float
        var stopCount: UInt32
        // 1 when the radial pipeline uses the multiply blend equation.
        var padding: UInt32 = 0
        var stopPositions: SIMD4<Float>
        var stopColor0: SIMD4<Float>
        var stopColor1: SIMD4<Float>
        var stopColor2: SIMD4<Float>
        var stopColor3: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
        var cameraOrigin: SIMD2<Float>
        var cameraScale: SIMD2<Float>
        var backdropSourceOrigin: SIMD2<Float>
        var backdropSourceSize: SIMD2<Float>

        init(
            viewportSize: SIMD2<Float>,
            cameraOrigin: SIMD2<Float> = .zero,
            cameraScale: SIMD2<Float> = SIMD2<Float>(repeating: 1),
            backdropSourceOrigin: SIMD2<Float> = .zero,
            backdropSourceSize: SIMD2<Float> = SIMD2<Float>(repeating: 1)
        ) {
            self.viewportSize = viewportSize
            self.cameraOrigin = cameraOrigin
            self.cameraScale = cameraScale
            self.backdropSourceOrigin = backdropSourceOrigin
            self.backdropSourceSize = backdropSourceSize
        }
    }

    struct TextureVertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var tint: SIMD4<Float>
        var coordinateSpace: Float = 0
        var transformRow0: SIMD2<Float> = SIMD2<Float>(1, 0)
        var transformRow1: SIMD2<Float> = SIMD2<Float>(0, 1)
        var transformTranslation: SIMD2<Float> = .zero
    }

    struct TextureUniforms {
        var brightness: Float
        var contrast: Float
        var saturation: Float
        var exposure: Float
        var temperature: Float
        var tint: Float
        var alphaMask: Float
        var premultipliedAlpha: Float
        var backdropMode: Float
        var backdropOpacity: Float
        var backdropBrightness: Float
        var backdropSaturation: Float
        var backdropDistortion: Float
        var backdropDepth: Float
        var backdropChromaticAberration: Float
        var backdropSpecularHighlights: Float
        var backdropPadding: Float
        var backdropSourceOrigin: SIMD2<Float>
        var backdropSourceSize: SIMD2<Float>
        var backdropFillOrigin: SIMD2<Float>
        var backdropFillSize: SIMD2<Float>
        var backdropBlurRadius: SIMD2<Float>
        var backdropFillCount: UInt32
        var backdropPadding0: UInt32 = 0
        var backdropPadding1: UInt32 = 0
        var backdropPadding2: UInt32 = 0
        var backdropFill0Start: SIMD4<Float>
        var backdropFill0End: SIMD4<Float>
        var backdropFill0From: SIMD2<Float>
        var backdropFill0To: SIMD2<Float>
        var backdropFill1Start: SIMD4<Float>
        var backdropFill1End: SIMD4<Float>
        var backdropFill1From: SIMD2<Float>
        var backdropFill1To: SIMD2<Float>
        var backdropFill0BlendMode: UInt32
        var backdropFill1BlendMode: UInt32
        var backdropFill0Kind: UInt32
        var backdropFill1Kind: UInt32
        var imagePatternFillType: UInt32
        var imagePatternTileScale: Float

        init(adjustments: ImageAdjustments? = nil, alphaMask: Bool = false, premultipliedAlpha: Bool = false) {
            let adjustments = adjustments ?? ImageAdjustments()
            brightness = Float(adjustments.brightness)
            contrast = Float(adjustments.contrast)
            saturation = Float(adjustments.saturation)
            exposure = Float(adjustments.exposure)
            temperature = Float(adjustments.temperature)
            tint = Float(adjustments.tint)
            self.alphaMask = alphaMask ? 1 : 0
            self.premultipliedAlpha = premultipliedAlpha ? 1 : 0
            backdropMode = 0
            backdropOpacity = 1
            backdropBrightness = 1
            backdropSaturation = 1
            backdropDistortion = 0
            backdropDepth = 0
            backdropChromaticAberration = 0
            backdropSpecularHighlights = 0
            backdropPadding = 0
            backdropSourceOrigin = .zero
            backdropSourceSize = SIMD2<Float>(repeating: 1)
            backdropFillOrigin = .zero
            backdropFillSize = SIMD2<Float>(repeating: 1)
            backdropBlurRadius = .zero
            backdropFillCount = 0
            backdropFill0Start = .zero
            backdropFill0End = .zero
            backdropFill0From = .zero
            backdropFill0To = SIMD2<Float>(0, 1)
            backdropFill1Start = .zero
            backdropFill1End = .zero
            backdropFill1From = .zero
            backdropFill1To = SIMD2<Float>(0, 1)
            backdropFill0BlendMode = 0
            backdropFill1BlendMode = 0
            backdropFill0Kind = 0
            backdropFill1Kind = 0
            imagePatternFillType = 2
            imagePatternTileScale = 1
        }

        fileprivate init(
            backdrop: EffectStyle,
            sourceBounds: Rect2D,
            fillBounds: Rect2D,
            opacity: Double,
            fillCount: Int,
            fills: [BackdropFill] = []
        ) {
            brightness = 0
            contrast = 1
            saturation = 1
            exposure = 0
            temperature = 6500
            tint = 0
            alphaMask = 0
            premultipliedAlpha = 0
            backdropMode = 1
            backdropOpacity = Float(min(max(opacity, 0), 1))
            backdropBrightness = Float(max(backdrop.brightness, 0))
            backdropSaturation = Float(max(backdrop.saturation, 0))
            backdropDistortion = Float(min(max(backdrop.distortion, 0), 1))
            backdropDepth = Float(min(max(backdrop.depth, 0), 1))
            backdropChromaticAberration = Float(min(max(backdrop.chromaticAberration, 0), 1))
            backdropSpecularHighlights = backdrop.hasSpecularHighlights ? 1 : 0
            backdropPadding = 0
            backdropSourceOrigin = SIMD2<Float>(Float(sourceBounds.minX), Float(sourceBounds.minY))
            backdropSourceSize = SIMD2<Float>(Float(max(sourceBounds.size.width, 0.0001)), Float(max(sourceBounds.size.height, 0.0001)))
            backdropFillOrigin = SIMD2<Float>(Float(fillBounds.minX), Float(fillBounds.minY))
            backdropFillSize = SIMD2<Float>(Float(max(fillBounds.size.width, 0.0001)), Float(max(fillBounds.size.height, 0.0001)))
            backdropBlurRadius = SIMD2<Float>(
                Float(max(backdrop.blur, 0) / max(sourceBounds.size.width, 0.0001)),
                Float(max(backdrop.blur, 0) / max(sourceBounds.size.height, 0.0001))
            )
            backdropFillCount = UInt32(max(fillCount, 0))
            let fill0 = fills.first
            let fill1 = fills.dropFirst().first
            backdropFill0Start = fill0?.stopColor0 ?? fill0?.color ?? .zero
            backdropFill0End = fill0?.stopColor1 ?? fill0?.color ?? .zero
            backdropFill0From = fill0.map { SIMD2<Float>(Float($0.gradientFrom.x), Float($0.gradientFrom.y)) } ?? .zero
            backdropFill0To = fill0.map { SIMD2<Float>(Float($0.gradientTo.x), Float($0.gradientTo.y)) } ?? SIMD2<Float>(0, 1)
            backdropFill1Start = fill1?.stopColor0 ?? fill1?.color ?? .zero
            backdropFill1End = fill1?.stopColor1 ?? fill1?.color ?? .zero
            backdropFill1From = fill1.map { SIMD2<Float>(Float($0.gradientFrom.x), Float($0.gradientFrom.y)) } ?? .zero
            backdropFill1To = fill1.map { SIMD2<Float>(Float($0.gradientTo.x), Float($0.gradientTo.y)) } ?? SIMD2<Float>(0, 1)
            backdropFill0BlendMode = fill0?.blendMode ?? 0
            backdropFill1BlendMode = fill1?.blendMode ?? 0
            backdropFill0Kind = fill0?.kind ?? 0
            backdropFill1Kind = fill1?.kind ?? 0
            imagePatternFillType = 2
            imagePatternTileScale = 1
        }
    }

    private struct ShadowUniforms {
        var color: SIMD4<Float>
        var sampleOffset: SIMD2<Float>
        var mode: Float
        var premultipliedAlpha: Float = 0
    }

    private struct BlurUniforms {
        var texelStep: SIMD2<Float>
        var radius: Float
        var padding: Float = 0

        init(texelStep: SIMD2<Float>, radius: Double) {
            self.texelStep = texelStep
            self.radius = Float(max(radius, 0))
        }
    }

    fileprivate struct BackdropFill {
        var color: SIMD4<Float>
        var gradientFrom: SIMD2<Float>
        var gradientTo: SIMD2<Float>
        var stopPositions: SIMD4<Float>
        var stopColor0: SIMD4<Float>
        var stopColor1: SIMD4<Float>
        var stopColor2: SIMD4<Float>
        var stopColor3: SIMD4<Float>
        var blendMode: UInt32
        var kind: UInt32
        var stopCount: UInt32
        var patternTileScale: Float
        var patternFillType: UInt32
        var padding0: UInt32 = 0
        var padding1: UInt32 = 0

        init(
            color: SIMD4<Float>,
            gradientFrom: SIMD2<Float> = .zero,
            gradientTo: SIMD2<Float> = SIMD2<Float>(0, 1),
            stopPositions: SIMD4<Float> = .zero,
            stopColors: [SIMD4<Float>] = [],
            blendMode: UInt32,
            kind: UInt32 = 0,
            stopCount: UInt32 = 0,
            patternTileScale: Float = 1,
            patternFillType: UInt32 = .max
        ) {
            self.color = color
            self.gradientFrom = gradientFrom
            self.gradientTo = gradientTo
            self.stopPositions = stopPositions
            let paddedColors = stopColors + Array(repeating: SIMD4<Float>(1, 1, 1, 1), count: max(0, 4 - stopColors.count))
            self.stopColor0 = paddedColors[0]
            self.stopColor1 = paddedColors[1]
            self.stopColor2 = paddedColors[2]
            self.stopColor3 = paddedColors[3]
            self.blendMode = blendMode
            self.kind = kind
            self.stopCount = stopCount
            self.patternTileScale = patternTileScale
            self.patternFillType = patternFillType
        }
    }

    private struct SelectedRenderNode {
        var node: RenderNode
        var ancestry: [RenderNode]
    }

    private struct ClipScope {
        var node: RenderNode
        var ancestry: [RenderNode]
    }

    private struct BlurSample {
        var offset: Point2D
        var weight: Double
    }

    private struct TextTextureKey: Hashable {
        var content: String
        var isFixedWidth: Bool
        var usesTextFrame: Bool
        var fontName: String
        var fontSize: Double
        var fontWeight: Double
        var lineSpacing: Double
        var lineHeight: Double?
        var glyphBounds: Rect2D?
        var lineSpacingBehaviour: Int?
        var kerning: Double
        var fontFeatures: [TextFontFeature]
        var horizontalAlignment: TextHorizontalAlignment
        var verticalAlignment: TextVerticalAlignment
        var width: Int
        var height: Int
        var color: ColorValue
        var opacity: Double
        var colorRuns: [TextData.ColorRun]
        var pixelScaleX: Float
        var pixelScaleY: Float
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let colorPipelineState: MTLRenderPipelineState
    private let linearGradientPipelineState: MTLRenderPipelineState
    private let radialGradientPipelineState: MTLRenderPipelineState
    private let gridPipelineState: MTLRenderPipelineState
    private let blendedColorPipelineStates: [String: MTLRenderPipelineState]
    private let blendedLinearGradientPipelineStates: [String: MTLRenderPipelineState]
    private let blendedRadialGradientPipelineStates: [String: MTLRenderPipelineState]
    private let stencilPipelineState: MTLRenderPipelineState
    private let texturePipelineState: MTLRenderPipelineState
    private let premultipliedTexturePipelineState: MTLRenderPipelineState
    private let shadowMaskPipelineState: MTLRenderPipelineState
    private let shadowTexturePipelineState: MTLRenderPipelineState
    private let blendedShadowTexturePipelineStates: [String: MTLRenderPipelineState]
    private let copyTexturePipelineState: MTLRenderPipelineState
    private let blurHorizontalPipelineState: MTLRenderPipelineState
    private let blurVerticalPipelineState: MTLRenderPipelineState
    private let blendedTexturePipelineStates: [String: MTLRenderPipelineState]
    private let contentStencilState: MTLDepthStencilState
    private let maskIncrementStencilState: MTLDepthStencilState
    private let maskDecrementStencilState: MTLDepthStencilState
    private let evenOddToggleStencilState: MTLDepthStencilState
    private let evenOddContentStencilState: MTLDepthStencilState
    private let textureLoader: MTKTextureLoader
    private let samplerState: MTLSamplerState
    private let patternSamplerState: MTLSamplerState
    private let textureArgumentEncoder: MTLArgumentEncoder
    private let shadowArgumentEncoder: MTLArgumentEncoder
    private let canvasQuadBuffer: MTLBuffer
    private let textureQuadBuffer: MTLBuffer
    private let geometryCache = GeometryCache()
    private var imageTextureCache: [ImageData: MTLTexture] = [:]
    private var patternTextureCache: [ImageData: MTLTexture] = [:]
    #if DEBUG
    private var patternResourceDiagnosticsLogged: Set<String> = []
    #endif
    private var textTextureCache: [TextTextureKey: MTLTexture] = [:]
    private var embeddedFontDescriptors: [String: CTFontDescriptor] = [:]
    private var embeddedFontResources: [EmbeddedFontResource] = []

    private struct EffectTextureKey: Hashable {
        var nodeID: NodeID
        var bounds: Rect2D
        var pixelScaleX: Float
        var pixelScaleY: Float
    }

    private struct BackdropSource {
        var texture: MTLTexture
        var viewport: CanvasViewport
    }

    private struct CachedColorDraw {
        var vertices: [Vertex]
        var primitive: MTLPrimitiveType
        var pipeline: MTLRenderPipelineState
        var stencilDepth: Int = 0
        var usesEvenOddStencil = false
    }

    private struct CachedRadialGradientDraw {
        var nodeID: NodeID
        var fillIndex: Int
        var vertices: [Vertex]
        var primitive: MTLPrimitiveType
        var pipeline: MTLRenderPipelineState
        var uniforms: RadialGradientUniforms
        var stencilDepth: Int = 0
        var usesEvenOddStencil = false
    }

    private struct CachedTextureDraw {
        var vertices: [TextureVertex]
        var pipeline: MTLRenderPipelineState
        var texture: MTLTexture
        var uniforms: TextureUniforms
        var backdropFills: [BackdropFill] = []
        // These are serialized fill resources (for example Sketch's noise
        // image fill), not rendered frame pixels. Keep the Metal texture
        // references with the cached command so the fast path has the same
        // material inputs as the first uncached frame.
        var backdropFillTextures: [MTLTexture?] = []
        var stencilDepth: Int = 0
        var usesEvenOddStencil = false
    }

    private struct CachedShadowDraw {
        var vertices: [TextureVertex]
        var uniforms: ShadowUniforms
        var mask: MTLTexture
        var blurredMask: MTLTexture
        var pipeline: MTLRenderPipelineState
        var stencilDepth: Int = 0
    }

    private enum CachedDraw {
        case color(CachedColorDraw)
        case radialGradient(CachedRadialGradientDraw)
        case texture(CachedTextureDraw)
        case shadow(CachedShadowDraw)
        case stencil(vertices: [Vertex], mode: ClipStencilMode, depth: Int)
    }

    private enum CachedCommandState {
        case content(Int, Bool)
        case texture(Int, Bool)
        case stencilIncrement(Int)
        case stencilDecrement(Int)
        case stencilEvenOddToggle(Int)
    }

    private struct StaticGPUScene {
        var indirectBuffer: MTLIndirectCommandBuffer
        var vertexBuffer: MTLBuffer
        var textureVertexBuffer: MTLBuffer?
        var textureUniformBuffers: [MTLBuffer?]
        var argumentBuffers: [MTLBuffer?]
        var backdropArgumentBuffers: [MTLBuffer]
        var radialGradientUniformBuffers: [MTLBuffer?]
        var radialGradientTargets: [(NodeID, Int)?]
        var resources: [any MTLResource]
        var cameraUniformBuffer: MTLBuffer
        var states: [CachedCommandState]
        // The effect value is resolved when the render plan is built. A pan
        // frame must not inspect the scene tree or effect list again.
        var backdropBlurRadius: Double?
    }

    private struct GlassSegmentEntry {
        var node: RenderNode
        var ancestry: [RenderNode]
        var drawChildren: Bool
    }

    private enum PendingGlassOperation {
        case staticSegment([GlassSegmentEntry])
        case backdrop(node: RenderNode, ancestry: [RenderNode])
    }

    private enum GlassRenderOperation {
        case staticSegment(Int)
    }

    // A compiled, ordered view of the scene tree. The logical tree remains
    // the source of truth; packets only remove repeated tree expansion from
    // the steady-state render loop.
    private struct RenderPacket {
        var node: RenderNode
        var ancestry: [RenderNode]
        var worldBounds: Rect2D
        var isLeaf: Bool
    }

    // The document transform is stable between scene revisions. Keep the
    // composed affine transform here so geometry encoding does not repeatedly
    // walk every ancestor for every vertex.
    private struct WorldTransform {
        var a: Double = 1
        var b: Double = 0
        var c: Double = 0
        var d: Double = 1
        var tx: Double = 0
        var ty: Double = 0

        func applying(to point: Point2D) -> Point2D {
            Point2D(
                x: a * point.x + c * point.y + tx,
                y: b * point.x + d * point.y + ty
            )
        }

        func concatenating(_ next: WorldTransform) -> WorldTransform {
            // Points are evaluated in child-local space first, then in the
            // parent space. Therefore the composed transform is `self * next`
            // (parent multiplied by child), not `next * self`. The reversed
            // order is invisible for an identity parent, but changes the
            // phase and placement of rotated children inside a group.
            WorldTransform(
                a: a * next.a + c * next.b,
                b: b * next.a + d * next.b,
                c: a * next.c + c * next.d,
                d: b * next.c + d * next.d,
                tx: a * next.tx + c * next.ty + tx,
                ty: b * next.tx + d * next.ty + ty
            )
        }

        static func local(for node: RenderNode) -> WorldTransform {
            // Imported Sketch rotations are expressed clockwise in the
            // document's y-down coordinate system. The Metal world matrix
            // uses the conventional positive-angle matrix, so negate the
            // serialized angle at this boundary. Keeping this conversion in
            // the world-transform compiler also makes path geometry and its
            // dash phase undergo the same transform.
            let radians = -node.transform.rotation * Double.pi / 180
            let cosValue = cos(radians)
            let sinValue = sin(radians)
            let scaleX = node.transform.scale.width
            let scaleY = node.transform.scale.height
            // Sketch applies the mirror after the local rotation (S * R),
            // rather than rotating an already mirrored basis (R * S).
            let a = cosValue * scaleX
            let b = sinValue * scaleY
            let c = -sinValue * scaleX
            let d = cosValue * scaleY
            let center = node.bounds.center
            return WorldTransform(
                a: a,
                b: b,
                c: c,
                d: d,
                tx: center.x - a * center.x - c * center.y,
                ty: center.y - b * center.x - d * center.y
            )
        }
    }

    private var effectTextureCache: [EffectTextureKey: RenderedEffectTexture] = [:]
    private var effectTextureCacheRevision: Int?
    private var subtreeBoundsCache: [NodeID: Rect2D] = [:]
    private var frameVertexBuffer: MTLBuffer?
    private var frameVertexOffset = 0
    private var frameVertexBuffers: [MTLBuffer] = []
    private var frameVertexBufferInUse: [Bool] = []
    private var frameVertexBufferCursor = -1
    private var activePipelineState: MTLRenderPipelineState?
    private var renderPackets: [RenderPacket] = []
    // Selection and hover overlays need only the selected packets. Keep an
    // index alongside the revision-scoped packet cache so overlay rendering
    // does not walk the complete scene tree for every click.
    private var renderPacketIndex: [NodeID: RenderPacket] = [:]
    private var renderPacketsRevision: Int?
    private var renderPacketsPageID: NodeID?
    private var renderPacketsCanUseFlatPath = false
    // Artboard clips, masks, and ShapeGroups have an ordered Metal command
    // stream and can be cached. Image-effect intermediates are generated by
    // frame-local Metal passes, so retain this revision-scoped eligibility bit
    // rather than inspecting the scene tree during pan/zoom.
    // Ordinary shadows are document-space GPU resources and can be retained
    // by the static command scene. Only effects whose result depends on the
    // current frame or backdrop must force the dynamic path.
    private var renderPacketsHaveNonCacheableEffects = false
    private var compiledWorldTransforms: [NodeID: WorldTransform] = [:]
    private var activeCompiledWorldTransforms: [NodeID: WorldTransform]?
    private var printedOvalTraceIDs = Set<NodeID>()
    private var pendingGeometryVertices: [Vertex] = []
    private var pendingGeometryPrimitive: MTLPrimitiveType?
    private var pendingGeometryPipeline: MTLRenderPipelineState?
    private var isCapturingStaticScene = false
    // The static command stream must retain the stencil depth at which each
    // paint command was captured. Inferring it only from neighboring mask
    // commands is unsafe because backdrop/inner-shadow/symbol passes can
    // insert commands between those transitions.
    private var staticCaptureStencilDepth = 0
    private var staticCaptureUsesEvenOddStencil = false
    private var activeClipStencilDepth = 0
    private var cachedDraws: [CachedDraw] = []
    private var staticGPUScene: StaticGPUScene?
    private var staticGPUSceneRevision: Int?
    private var staticGPUScenePageID: NodeID?
    private var staticGPUSceneFailedRevision: Int?
    private var backdropPlanRevision: Int?
    private var backdropPlanPageID: NodeID?
    private var backdropNodeIDs: Set<NodeID> = []
    private var backdropSubtreeNodeIDs: Set<NodeID> = []
    private var backdropTraceNodes: [(name: String, bounds: Rect2D, transform: Transform2D, hasBackdrop: Bool)] = []
    private var glassRenderOperations: [GlassRenderOperation] = []
    private var glassStaticSegments: [StaticGPUScene] = []
    private var glassLabelScene: StaticGPUScene?
    private var backdropPlaceholderTexture: MTLTexture?
    private var activeFrameUniforms = Uniforms(viewportSize: .zero)
    private var glassPlanRevision: Int?
    private var glassPlanPageID: NodeID?
    // Backdrop copies and blur targets are command-buffer-local resources.
    // The completion callback is invoked on a Metal-owned thread, so this
    // pool must not hop through the main actor for every temporary texture.
    // That hop caused a task backlog during pan/zoom and made the GPU path
    // appear CPU-bound.
    private final class TransientTexturePool {
        final class Lease: @unchecked Sendable {
            let texture: MTLTexture
            private let releaseAction: () -> Void

            init(texture: MTLTexture, releaseAction: @escaping () -> Void) {
                self.texture = texture
                self.releaseAction = releaseAction
            }

            func release() {
                releaseAction()
            }
        }

        private struct Key: Hashable {
            var width: Int
            var height: Int
            var pixelFormat: UInt64
            var usage: UInt64
        }

        private struct Slot {
            var texture: MTLTexture
            var inUse: Bool
        }

        private let lock = NSLock()
        private var slots: [Key: [Slot]] = [:]

        func acquire(
            device: MTLDevice,
            width: Int,
            height: Int,
            pixelFormat: MTLPixelFormat,
            usage: MTLTextureUsage
        ) -> Lease? {
            guard width > 0, height > 0,
                  width <= 16_384,
                  height <= 16_384 else {
                print("[MetalTexture] rejected pooled texture \(width)x\(height) (maximum 16384)")
                return nil
            }
            let key = Key(
                width: max(width, 1),
                height: max(height, 1),
                pixelFormat: UInt64(pixelFormat.rawValue),
                usage: UInt64(usage.rawValue)
            )

            lock.lock()
            if var keySlots = slots[key],
               let index = keySlots.firstIndex(where: { !$0.inUse }) {
                keySlots[index].inUse = true
                let texture = keySlots[index].texture
                slots[key] = keySlots
                lock.unlock()
                return Lease(
                    texture: texture,
                    releaseAction: { [weak self] in self?.release(key: key, index: index) }
                )
            }
            lock.unlock()

            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixelFormat,
                width: key.width,
                height: key.height,
                mipmapped: false
            )
            descriptor.storageMode = .private
            descriptor.usage = usage
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                return nil
            }

            lock.lock()
            var keySlots = slots[key] ?? []
            let index = keySlots.count
            keySlots.append(Slot(texture: texture, inUse: true))
            slots[key] = keySlots
            lock.unlock()
            return Lease(
                texture: texture,
                releaseAction: { [weak self] in self?.release(key: key, index: index) }
            )
        }

        private func release(key: Key, index: Int) {
            lock.lock()
            defer { lock.unlock() }
            guard var keySlots = slots[key], keySlots.indices.contains(index) else { return }
            keySlots[index].inUse = false
            slots[key] = keySlots
        }
    }

    private final class FrameLimiter: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var count = 0

        init(limit: Int) {
            self.limit = max(limit, 1)
        }

        var canAcquire: Bool {
            lock.lock()
            defer { lock.unlock() }
            return count < limit
        }

        func acquire() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard count < limit else { return false }
            count += 1
            return true
        }

        func release() {
            lock.lock()
            count = max(0, count - 1)
            lock.unlock()
        }
    }

    private let transientTexturePool = TransientTexturePool()
    // Keep a small bounded queue of GPU frames. Submitting an unbounded number
    // of full glass passes makes AppKit input outrun Metal and turns latency
    // into visible stutter. The counter is released on Metal's completion
    // thread, so frame completion does not enqueue work on the main actor.
    // A glass frame contains ordered backdrop copies and blur passes. Keeping
    // more than one such frame in flight makes camera input render stale
    // frames in sequence instead of showing the latest state.
    private let frameLimiter = FrameLimiter(limit: 1)
    private var perfFrameNumber = 0
    private var backdropTraceFrame = 0
    private var perfNodeVisits = 0
    private var perfVertices = 0
    private var perfDrawCalls = 0
    private var perfAuxiliaryCommandBuffers = 0
    private var perfUsedStaticGPUScene = false
    // Test/diagnostic signal for the pan/zoom fast path. This is intentionally
    // renderer state rather than a scene query, so reading it never walks the
    // document tree.
    private(set) var didUseStaticGPUScene = false
    private var perfRenderPacketsRebuilt = false
    private var perfFrameLimiterDrops = 0
    private var perfSceneTraversalSkipped = false
    private var compiledMaskNodes = 0
    private var compiledClipNodes = 0
    private var perfScenePrepareMs = 0.0
    private var perfTextureAcquireMs = 0.0
    private var perfGlassEncodeMs = 0.0
    private var perfBackdropSourceMs = 0.0
    private var perfBlurEncodeMs = 0.0
    private var perfRenderPasses = 0
    private var perfBackdropCount = 0
    private var perfBlurPasses = 0
    var canSubmitFrame: Bool { frameLimiter.canAcquire }

    // The view uses this to retry the latest viewport after the in-flight
    // command buffer releases the frame slot. It is a notification only; it
    // never waits for the GPU or performs rendering work on the callback.
    var frameCompletionHandler: (@Sendable () -> Void)?

    init?(device: MTLDevice, embeddedFonts: [EmbeddedFontResource] = []) {
        self.device = device
        guard let commandQueue = device.makeCommandQueue() else {
            print("[MetalInit] failed: makeCommandQueue")
            return nil
        }
        self.commandQueue = commandQueue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            print("[MetalInit] failed: makeLibrary: \(error); shaderSourceLength=\(Self.shaderSource.utf8.count)")
            return nil
        }
        func function(_ name: String) -> MTLFunction? {
            guard let result = library.makeFunction(name: name) else {
                print("[MetalInit] failed: missing function \(name)")
                return nil
            }
            return result
        }
        guard let vertexFunction = function("canvasVertexShader"),
              let fragmentFunction = function("canvasFragmentShader"),
              let linearGradientFragmentFunction = function("canvasLinearGradientFragmentShader"),
              let radialGradientFragmentFunction = function("canvasRadialGradientFragmentShader"),
              let gridVertexFunction = function("canvasGridVertexShader"),
              let gridFragmentFunction = function("canvasGridFragmentShader"),
              let textureVertexFunction = function("canvasTextureVertexShader"),
              let textureFragmentFunction = function("canvasTextureFragmentShader"),
              let shadowFragmentFunction = function("canvasShadowFragmentShader"),
              let copyTextureFragmentFunction = function("canvasCopyFragmentShader"),
              let blurHorizontalFunction = function("canvasBlurHorizontalFragmentShader"),
              let blurVerticalFunction = function("canvasBlurVerticalFragmentShader") else {
            return nil
        }
        self.textureArgumentEncoder = textureFragmentFunction.makeArgumentEncoder(bufferIndex: 0)
        self.shadowArgumentEncoder = shadowFragmentFunction.makeArgumentEncoder(bufferIndex: 0)

        func configureBlend(_ attachment: MTLRenderPipelineColorAttachmentDescriptor, mode: String) {
            let normalized = mode.lowercased()
            attachment.isBlendingEnabled = true
            attachment.sourceAlphaBlendFactor = .sourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            attachment.alphaBlendOperation = .add

            switch normalized {
            case "multiply":
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .destinationColor
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            case "screen":
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .oneMinusDestinationColor
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            case "darken":
                attachment.rgbBlendOperation = .min
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
            case "lighten":
                attachment.rgbBlendOperation = .max
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
            case "pluslighter":
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
            case "plusdarker":
                // Sketch's plusDarker is source + destination - 1. Metal's
                // fixed-function blend state has no subtract-one constant;
                // multiply is the closest stable hardware composition for
                // the light separator fills used by the Sketch template.
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .destinationColor
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            default:
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .sourceAlpha
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            }
        }

        func makeColorPipelineDescriptor(vertexFunction: MTLFunction, fragmentFunction: MTLFunction, blendMode: String? = nil, writeMask: MTLColorWriteMask = .all) -> MTLRenderPipelineDescriptor {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            descriptor.supportIndirectCommandBuffers = true
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
            descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
            descriptor.colorAttachments[0].writeMask = writeMask
            if let blendMode {
                configureBlend(descriptor.colorAttachments[0], mode: blendMode)
            }
            return descriptor
        }

        do {
            colorPipelineState = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: vertexFunction, fragmentFunction: fragmentFunction, blendMode: "normal"))
        } catch {
            print("[MetalInit] failed: color pipeline: \(error)")
            return nil
        }

        do {
            linearGradientPipelineState = try device.makeRenderPipelineState(
                descriptor: makeColorPipelineDescriptor(
                    vertexFunction: vertexFunction,
                    fragmentFunction: linearGradientFragmentFunction,
                    blendMode: "normal"
                )
            )
        } catch {
            print("[MetalInit] failed: linear gradient pipeline: \(error)")
            return nil
        }

        do {
            radialGradientPipelineState = try device.makeRenderPipelineState(
                descriptor: makeColorPipelineDescriptor(
                    vertexFunction: vertexFunction,
                    fragmentFunction: radialGradientFragmentFunction,
                    blendMode: "normal"
                )
            )
        } catch {
            print("[MetalInit] failed: radial gradient pipeline: \(error)")
            return nil
        }

        do {
            gridPipelineState = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: gridVertexFunction, fragmentFunction: gridFragmentFunction, blendMode: "normal"))
        } catch {
            print("[MetalInit] failed: grid pipeline: \(error)")
            return nil
        }

        do {
            stencilPipelineState = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: vertexFunction, fragmentFunction: fragmentFunction, writeMask: []))
        } catch {
            print("[MetalInit] failed: stencil pipeline: \(error)")
            return nil
        }

        do {
            texturePipelineState = try device.makeRenderPipelineState(descriptor: {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = textureVertexFunction
                descriptor.fragmentFunction = textureFragmentFunction
                descriptor.supportIndirectCommandBuffers = true
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
                descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
                configureBlend(descriptor.colorAttachments[0], mode: "normal")
                return descriptor
            }())
        } catch {
            print("[MetalInit] failed: texture pipeline: \(error)")
            return nil
        }

        do {
            premultipliedTexturePipelineState = try device.makeRenderPipelineState(descriptor: {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = textureVertexFunction
                descriptor.fragmentFunction = textureFragmentFunction
                descriptor.supportIndirectCommandBuffers = true
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
                descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
                let attachment = descriptor.colorAttachments[0]!
                attachment.isBlendingEnabled = true
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.alphaBlendOperation = .add
                attachment.sourceAlphaBlendFactor = .sourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return descriptor
            }())
        } catch {
            print("[MetalInit] failed: premultiplied texture pipeline: \(error)")
            return nil
        }

        do {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            descriptor.supportIndirectCommandBuffers = false
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            // A shadow mask is coverage data, not a composited color layer.
            // Blending here would accumulate overlapping mesh triangles before
            // the Gaussian pass and can create rectangular mask regions.
            descriptor.colorAttachments[0].isBlendingEnabled = false
            descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
            descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
            shadowMaskPipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("[MetalInit] failed: shadow mask pipeline: \(error)")
            return nil
        }

        do {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = textureVertexFunction
            descriptor.fragmentFunction = shadowFragmentFunction
            descriptor.supportIndirectCommandBuffers = true
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
            descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
            configureBlend(descriptor.colorAttachments[0], mode: "normal")
            shadowTexturePipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("[MetalInit] failed: shadow texture pipeline: \(error)")
            return nil
        }

        do {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = textureVertexFunction
            descriptor.fragmentFunction = copyTextureFragmentFunction
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            descriptor.colorAttachments[0].isBlendingEnabled = false
            copyTexturePipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("[MetalInit] failed: copy texture pipeline: \(error)")
            return nil
        }

        do {
            let horizontalDescriptor = MTLRenderPipelineDescriptor()
            horizontalDescriptor.vertexFunction = textureVertexFunction
            horizontalDescriptor.fragmentFunction = blurHorizontalFunction
            // Blur intermediates contain linear shader values. They are not
            // display surfaces, so do not encode/decode sRGB at every pass.
            horizontalDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            horizontalDescriptor.colorAttachments[0].isBlendingEnabled = false
            blurHorizontalPipelineState = try device.makeRenderPipelineState(descriptor: horizontalDescriptor)

            let verticalDescriptor = MTLRenderPipelineDescriptor()
            verticalDescriptor.vertexFunction = textureVertexFunction
            verticalDescriptor.fragmentFunction = blurVerticalFunction
            verticalDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            verticalDescriptor.colorAttachments[0].isBlendingEnabled = false
            blurVerticalPipelineState = try device.makeRenderPipelineState(descriptor: verticalDescriptor)
        } catch {
            print("[MetalInit] failed: blur pipeline: \(error)")
            return nil
        }

        // Keep every Sketch blend name addressable. The fixed-function cases
        // below have exact/close hardware mappings; unsupported Porter-Duff
        // color modes intentionally fall back to normal until shader-side
        // compositing is available, rather than being dropped at import time.
        let supportedBlendModes = [
            "multiply", "screen", "darken", "lighten", "plusLighter", "plusDarker",
            "colorBurn", "colorDodge", "overlay", "softLight", "hardLight",
            "difference", "exclusion", "hue", "saturation", "color", "luminosity"
        ]
        var colorBlendStates: [String: MTLRenderPipelineState] = [:]
        var linearGradientBlendStates: [String: MTLRenderPipelineState] = [:]
        var radialGradientBlendStates: [String: MTLRenderPipelineState] = [:]
        var textureBlendStates: [String: MTLRenderPipelineState] = [:]
        var shadowTextureBlendStates: [String: MTLRenderPipelineState] = [:]
        for mode in supportedBlendModes {
            do {
                colorBlendStates[mode.lowercased()] = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: vertexFunction, fragmentFunction: fragmentFunction, blendMode: mode))
                linearGradientBlendStates[mode.lowercased()] = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: vertexFunction, fragmentFunction: linearGradientFragmentFunction, blendMode: mode))
                radialGradientBlendStates[mode.lowercased()] = try device.makeRenderPipelineState(descriptor: makeColorPipelineDescriptor(vertexFunction: vertexFunction, fragmentFunction: radialGradientFragmentFunction, blendMode: mode))
                textureBlendStates[mode.lowercased()] = try device.makeRenderPipelineState(descriptor: {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = textureVertexFunction
                    descriptor.fragmentFunction = textureFragmentFunction
                    descriptor.supportIndirectCommandBuffers = true
                    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                    descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
                    descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
                    configureBlend(descriptor.colorAttachments[0], mode: mode)
                    return descriptor
                }())
                shadowTextureBlendStates[mode.lowercased()] = try device.makeRenderPipelineState(descriptor: {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = textureVertexFunction
                    descriptor.fragmentFunction = shadowFragmentFunction
                    descriptor.supportIndirectCommandBuffers = true
                    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                    descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
                    descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
                    configureBlend(descriptor.colorAttachments[0], mode: mode)
                    return descriptor
                }())
            } catch {
                print("[MetalInit] failed: blend pipeline mode=\(mode): \(error)")
                return nil
            }
        }
        blendedColorPipelineStates = colorBlendStates
        blendedLinearGradientPipelineStates = linearGradientBlendStates
        blendedRadialGradientPipelineStates = radialGradientBlendStates
        blendedTexturePipelineStates = textureBlendStates
        blendedShadowTexturePipelineStates = shadowTextureBlendStates

        func makeStencilState(
            compare: MTLCompareFunction,
            pass: MTLStencilOperation,
            readMask: UInt32 = 0xFF,
            writeMask: UInt32 = 0xFF
        ) -> MTLDepthStencilState? {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = .always

            let stencil = MTLStencilDescriptor()
            stencil.stencilCompareFunction = compare
            stencil.stencilFailureOperation = .keep
            stencil.depthFailureOperation = .keep
            stencil.depthStencilPassOperation = pass
            stencil.readMask = readMask
            stencil.writeMask = writeMask

            descriptor.frontFaceStencil = stencil
            descriptor.backFaceStencil = stencil
            return device.makeDepthStencilState(descriptor: descriptor)
        }

        guard let contentStencilState = makeStencilState(compare: .equal, pass: .keep),
              let maskIncrementStencilState = makeStencilState(compare: .equal, pass: .incrementClamp),
              let maskDecrementStencilState = makeStencilState(compare: .equal, pass: .decrementClamp),
              let evenOddToggleStencilState = makeStencilState(
                compare: .equal, pass: .invert, readMask: 0x7F, writeMask: 0x80
              ),
              let evenOddContentStencilState = makeStencilState(compare: .equal, pass: .keep) else {
            print("[MetalInit] failed: stencil state")
            return nil
        }
        self.contentStencilState = contentStencilState
        self.maskIncrementStencilState = maskIncrementStencilState
        self.maskDecrementStencilState = maskDecrementStencilState
        self.evenOddToggleStencilState = evenOddToggleStencilState
        self.evenOddContentStencilState = evenOddContentStencilState

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .notMipmapped
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        samplerDescriptor.supportArgumentBuffers = true
        let patternSamplerDescriptor = MTLSamplerDescriptor()
        // Pattern fills must sample the packaged source texel data directly.
        // Generating/selecting mip levels changes the apparent grain size as
        // the canvas is zoomed or the same texture is shown in a thumbnail.
        // Sketch's image-pattern semantics are a repeated source image, not a
        // prefiltered backdrop.  Keep linear interpolation at the texel
        // boundary, but never introduce a generated mip level.
        patternSamplerDescriptor.minFilter = .linear
        patternSamplerDescriptor.magFilter = .linear
        patternSamplerDescriptor.mipFilter = .notMipmapped
        patternSamplerDescriptor.sAddressMode = .repeat
        patternSamplerDescriptor.tAddressMode = .repeat
        patternSamplerDescriptor.supportArgumentBuffers = true
        guard let samplerState = device.makeSamplerState(descriptor: samplerDescriptor),
              let patternSamplerState = device.makeSamplerState(descriptor: patternSamplerDescriptor) else {
            print("[MetalInit] failed: sampler state")
            return nil
        }
        self.samplerState = samplerState
        self.patternSamplerState = patternSamplerState
        let quadColor = SIMD4<Float>(1, 1, 1, 1)
        let quadVertices: [Vertex] = [
            Vertex(position: SIMD2<Float>(0, 0), color: quadColor, coordinateSpace: 2),
            Vertex(position: SIMD2<Float>(1, 0), color: quadColor, coordinateSpace: 2),
            Vertex(position: SIMD2<Float>(0, 1), color: quadColor, coordinateSpace: 2),
            Vertex(position: SIMD2<Float>(1, 1), color: quadColor, coordinateSpace: 2)
        ]
        guard let canvasQuadBuffer = device.makeBuffer(
            bytes: quadVertices,
            length: MemoryLayout<Vertex>.stride * quadVertices.count,
            options: .storageModeShared
        ) else {
            print("[MetalInit] failed: canvas quad buffer")
            return nil
        }
        self.canvasQuadBuffer = canvasQuadBuffer
        let textureQuadVertices: [TextureVertex] = [
            TextureVertex(position: SIMD2<Float>(0, 0), texCoord: SIMD2<Float>(0, 0), tint: quadColor, coordinateSpace: 2),
            TextureVertex(position: SIMD2<Float>(1, 0), texCoord: SIMD2<Float>(1, 0), tint: quadColor, coordinateSpace: 2),
            TextureVertex(position: SIMD2<Float>(0, 1), texCoord: SIMD2<Float>(0, 1), tint: quadColor, coordinateSpace: 2),
            TextureVertex(position: SIMD2<Float>(1, 1), texCoord: SIMD2<Float>(1, 1), tint: quadColor, coordinateSpace: 2)
        ]
        guard let textureQuadBuffer = device.makeBuffer(
            bytes: textureQuadVertices,
            length: MemoryLayout<TextureVertex>.stride * textureQuadVertices.count,
            options: .storageModeShared
        ) else {
            print("[MetalInit] failed: texture quad buffer")
            return nil
        }
        self.textureQuadBuffer = textureQuadBuffer
        self.textureLoader = MTKTextureLoader(device: device)
        setEmbeddedFonts(embeddedFonts)
    }

    func setEmbeddedFonts(_ resources: [EmbeddedFontResource]) {
        guard resources != embeddedFontResources else { return }
        embeddedFontResources = resources
        embeddedFontDescriptors.removeAll(keepingCapacity: true)
        for resource in resources {
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(resource.data as CFData) as? [CTFontDescriptor] else {
                continue
            }
            for descriptor in descriptors {
                guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else {
                    continue
                }
                embeddedFontDescriptors[name] = descriptor
            }
        }
        textTextureCache.removeAll(keepingCapacity: true)
        staticGPUScene = nil
        staticGPUSceneRevision = nil
        staticGPUScenePageID = nil
        staticGPUSceneFailedRevision = nil
        backdropPlanRevision = nil
        backdropPlanPageID = nil
        backdropNodeIDs.removeAll(keepingCapacity: true)
        backdropSubtreeNodeIDs.removeAll(keepingCapacity: true)
#if DEBUG
        backdropTraceNodes.removeAll(keepingCapacity: true)
#endif
        invalidateGlassPlan()
    }

    private func invalidateGlassPlan() {
        glassRenderOperations.removeAll(keepingCapacity: true)
        glassStaticSegments.removeAll(keepingCapacity: true)
        glassLabelScene = nil
        glassPlanRevision = nil
        glassPlanPageID = nil
    }
    func draw(
        targetTexture: MTLTexture,
        drawableSize: CGSize,
        backingScale: CGFloat,
        viewport: CanvasViewport,
        renderScene: RenderScene?,
        interactionOverlay: CanvasMetalInteractionOverlay = .empty,
        completeRender: Bool = false
    ) -> MTLCommandBuffer? {
        guard targetTexture.device.registryID == device.registryID,
              targetTexture.textureType == .type2D,
              targetTexture.sampleCount == 1,
              targetTexture.pixelFormat == .bgra8Unorm,
              targetTexture.usage.contains(.renderTarget) else {
            print("[MetalFrame] rejected target texture: expected a single-sample BGRA8 2D render target from the renderer device")
            return nil
        }
        guard frameLimiter.acquire() else {
            perfFrameLimiterDrops += 1
            return nil
        }
        var frameWasSubmitted = false
        defer {
            if !frameWasSubmitted {
                frameLimiter.release()
            }
        }
        perfFrameNumber += 1
        let cpuStart = DispatchTime.now().uptimeNanoseconds
        perfNodeVisits = 0
        perfVertices = 0
        perfDrawCalls = 0
        perfAuxiliaryCommandBuffers = 0
        perfUsedStaticGPUScene = false
        didUseStaticGPUScene = false
        perfRenderPacketsRebuilt = false
        perfSceneTraversalSkipped = false
        perfScenePrepareMs = 0
        perfTextureAcquireMs = 0
        perfGlassEncodeMs = 0
        perfBackdropSourceMs = 0
        perfBlurEncodeMs = 0
        perfRenderPasses = 0
        perfBackdropCount = 0
        perfBlurPasses = 0
        let pageTrace = renderScene.map { scene in
            renderPacketsPageID != scene.pageID || renderPacketsRevision != scene.revision
        } ?? false
        let pageTraceStart = DispatchTime.now().uptimeNanoseconds
        if pageTrace, let renderScene {
            print("[PagePerf] Metal begin page=\(renderScene.pageName) id=\(renderScene.pageID) revision=\(renderScene.revision) roots=\(renderScene.rootNodes.count)")
        }
        let scenePrepareStart = DispatchTime.now().uptimeNanoseconds
        if let renderScene,
           renderPacketsPageID != renderScene.pageID {
            // A page switch is a scene identity change even when a caller
            // accidentally reuses a revision. Never reuse another page's
            // ordered packets or indirect Metal command data.
            renderPackets.removeAll(keepingCapacity: true)
            renderPacketIndex.removeAll(keepingCapacity: true)
            renderPacketsRevision = nil
            renderPacketsPageID = nil
            staticGPUScene = nil
            staticGPUSceneRevision = nil
            staticGPUScenePageID = nil
            staticGPUSceneFailedRevision = nil
            backdropPlanRevision = nil
            backdropPlanPageID = nil
            backdropNodeIDs.removeAll(keepingCapacity: true)
            backdropSubtreeNodeIDs.removeAll(keepingCapacity: true)
            invalidateGlassPlan()
        }
        if let revision = renderScene?.revision {
            if effectTextureCacheRevision != revision {
                effectTextureCache.removeAll(keepingCapacity: true)
                subtreeBoundsCache.removeAll(keepingCapacity: true)
                effectTextureCacheRevision = revision
            }
            if renderPacketsRevision != revision {
                compileRenderPackets(in: renderScene?.rootNodes ?? [])
                perfRenderPacketsRebuilt = true
                renderPacketsRevision = revision
                renderPacketsPageID = renderScene?.pageID
                staticGPUScene = nil
                staticGPUSceneRevision = nil
                staticGPUScenePageID = nil
                staticGPUSceneFailedRevision = nil
                rebuildBackdropPlan(for: renderScene!)
                invalidateGlassPlan()
                if pageTrace {
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - scenePrepareStart) / 1_000_000
                    print("[PagePerf] Metal scene prepare ms=\(String(format: "%.2f", ms)) packets=\(renderPackets.count) backdropNodes=\(backdropNodeIDs.count)")
                }
            }
        } else {
            effectTextureCache.removeAll(keepingCapacity: true)
            subtreeBoundsCache.removeAll(keepingCapacity: true)
            effectTextureCacheRevision = nil
            renderPackets.removeAll(keepingCapacity: true)
            renderPacketIndex.removeAll(keepingCapacity: true)
            renderPacketsRevision = nil
            renderPacketsPageID = nil
            renderPacketsCanUseFlatPath = false
            renderPacketsHaveNonCacheableEffects = false
            compiledWorldTransforms.removeAll(keepingCapacity: true)
            activeCompiledWorldTransforms = nil
            staticGPUScene = nil
            staticGPUSceneRevision = nil
            staticGPUScenePageID = nil
            staticGPUSceneFailedRevision = nil
            backdropPlanRevision = nil
            backdropPlanPageID = nil
            backdropNodeIDs.removeAll(keepingCapacity: true)
            backdropSubtreeNodeIDs.removeAll(keepingCapacity: true)
            invalidateGlassPlan()
        }
        perfScenePrepareMs = Double(DispatchTime.now().uptimeNanoseconds - scenePrepareStart) / 1_000_000
        // Render the editor canvas at 2x resolution, then resolve it through
        // Metal's linear copy pass. This preserves Sketch's sub-pixel stroke
        // data while giving narrow vector paths stable multi-sample coverage.
        let requestedCanvasSupersample: CGFloat = 2
        // A drawable can be larger than the device's maximum 2D texture
        // dimension (for example, a large external display at 2x scale).
        // Derive the supersample factor from the actual viewport instead of
        // allowing the intermediate scene/depth targets to trigger Metal's
        // validation assertion. This is a render-target capability limit, not
        // a document-specific workaround.
        let maxRenderTextureDimension: CGFloat = 16_384
        let largestDrawableDimension = max(drawableSize.width, drawableSize.height)
        let canvasSupersample = min(
            requestedCanvasSupersample,
            maxRenderTextureDimension / max(largestDrawableDimension, 1)
        )
        if canvasSupersample < requestedCanvasSupersample, Self.verboseTraceEnabled {
            print("[MetalTexture] supersample reduced from \(requestedCanvasSupersample) to \(canvasSupersample) for drawable \(drawableSize.width)x\(drawableSize.height)")
        }
        let rasterSize = CGSize(
            width: drawableSize.width * canvasSupersample,
            height: drawableSize.height * canvasSupersample
        )
        let rasterWidth = min(max(1, Int(rasterSize.width.rounded(.up))), Int(maxRenderTextureDimension))
        let rasterHeight = min(max(1, Int(rasterSize.height.rounded(.up))), Int(maxRenderTextureDimension))
        let textureAcquireStart = DispatchTime.now().uptimeNanoseconds
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let depthStencilTexture = makeTransientTexture(
                width: rasterWidth,
                height: rasterHeight,
                pixelFormat: .depth32Float_stencil8,
                usage: [.renderTarget],
                commandBuffer: commandBuffer
              ),
              let sceneColorTexture = makeTransientTexture(
                width: rasterWidth,
                height: rasterHeight,
                pixelFormat: .bgra8Unorm,
                usage: [.renderTarget, .shaderRead],
                commandBuffer: commandBuffer
              ) else {
            return nil
        }
        perfTextureAcquireMs = Double(DispatchTime.now().uptimeNanoseconds - textureAcquireStart) / 1_000_000
        // Once the scene and its viewport-dependent GPU resources are valid,
        // a pan/zoom frame must not traverse RenderNode again. CPU only
        // encodes Metal commands here; rasterization, sampling and blur stay
        // on the GPU. Do this check after resource invalidation so a resize
        // cannot be reported as a false cache hit.
        if let renderScene {
            let glassCacheReady = !backdropNodeIDs.isEmpty
                && glassPlanRevision == renderScene.revision
                && glassPlanPageID == renderScene.pageID
                && !glassStaticSegments.isEmpty
            let flatCacheReady = backdropNodeIDs.isEmpty
                && staticGPUSceneRevision == renderScene.revision
                && staticGPUScenePageID == renderScene.pageID
                && staticGPUScene != nil
            perfSceneTraversalSkipped = !interactionOverlay.hasGeometryPreview
                && !perfRenderPacketsRebuilt
                && (glassCacheReady || flatCacheReady)
        }
        let frameCompletionHandler = self.frameCompletionHandler
        commandBuffer.addCompletedHandler { [frameLimiter] _ in
            frameLimiter.release()
            frameCompletionHandler?()
        }
        commandBuffer.addCompletedHandler { buffer in
            guard buffer.status != .completed else { return }
            print("[MetalFrame] status=\(buffer.status.rawValue) error=\(String(describing: buffer.error))")
        }

        let needsBackdropStencil = !backdropNodeIDs.isEmpty
        // Keep the proven single-pass drawable path active until the ordered
        // glass graph has a verified final drawable submission. It must not
        // be allowed to replace the whole frame with a clear color.
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = sceneColorTexture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1)
        descriptor.depthAttachment.texture = depthStencilTexture
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .dontCare
        descriptor.depthAttachment.clearDepth = 1
        descriptor.stencilAttachment.texture = depthStencilTexture
        descriptor.stencilAttachment.loadAction = .clear
        descriptor.stencilAttachment.storeAction = needsBackdropStencil ? .store : .dontCare
        descriptor.stencilAttachment.clearStencil = 0

        descriptor.stencilAttachment.loadAction = .clear
        descriptor.stencilAttachment.clearStencil = 0
        descriptor.stencilAttachment.storeAction = needsBackdropStencil ? .store : .dontCare
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.clearDepth = 1
        descriptor.depthAttachment.storeAction = .dontCare

        let viewportSize = SIMD2<Float>(Float(max(rasterSize.width, 1)), Float(max(rasterSize.height, 1)))
        let displayScale = SIMD2<Float>(
            Float(backingScale * canvasSupersample),
            Float(backingScale * canvasSupersample)
        )
        var uniforms = Uniforms(
            viewportSize: viewportSize,
            cameraOrigin: SIMD2<Float>(Float(viewport.origin.x), Float(viewport.origin.y)),
            cameraScale: SIMD2<Float>(
                Float(viewport.zoomScale) * displayScale.x,
                Float(viewport.zoomScale) * displayScale.y
            )
        )
        // The color attachment is sized from the drawable acquired for this
        // frame.  Do not derive the backdrop UV domain from
        // `viewport.viewportSize`: that value is editor state and can still
        // contain the bootstrap 1x1 size during the first frame after the
        // view is attached (or the previous view size during a resize).  A
        // mismatch here makes a current-frame backdrop sample the wrong
        // document region, which presents as recursive glass content.
        let logicalDrawableSize = Size2D(
            width: Double(drawableSize.width) / max(Double(backingScale), 1),
            height: Double(drawableSize.height) / max(Double(backingScale), 1)
        )
        let backdropViewport = CanvasViewport(
            origin: viewport.origin,
            zoomScale: viewport.zoomScale,
            viewportSize: logicalDrawableSize
        )
        let backdropDocumentRect = backdropViewport.visibleDocumentRect.normalized
        uniforms.backdropSourceOrigin = SIMD2<Float>(
            Float(backdropDocumentRect.origin.x),
            Float(backdropDocumentRect.origin.y)
        )
        uniforms.backdropSourceSize = SIMD2<Float>(
            Float(max(backdropDocumentRect.size.width, 0.0001)),
            Float(max(backdropDocumentRect.size.height, 0.0001))
        )
        activeFrameUniforms = uniforms

#if DEBUG
        if Self.verboseTraceEnabled && !backdropNodeIDs.isEmpty {
            backdropTraceFrame += 1
            print("[BackdropTrace] frame=\(backdropTraceFrame) " +
                  "viewportOrigin=(\(viewport.origin.x),\(viewport.origin.y)) " +
                  "zoom=\(viewport.zoomScale) " +
                  "drawable=(\(drawableSize.width),\(drawableSize.height)) " +
                  "raster=(\(rasterSize.width),\(rasterSize.height)) " +
                  "logical=(\(logicalDrawableSize.width),\(logicalDrawableSize.height)) " +
                  "cameraOrigin=(\(uniforms.cameraOrigin.x),\(uniforms.cameraOrigin.y)) " +
                  "cameraScale=(\(uniforms.cameraScale.x),\(uniforms.cameraScale.y)) " +
                  "sourceOrigin=(\(uniforms.backdropSourceOrigin.x),\(uniforms.backdropSourceOrigin.y)) " +
                  "sourceSize=(\(uniforms.backdropSourceSize.x),\(uniforms.backdropSourceSize.y))")
        }
#endif

        // Backdrop effects are ordered paint operations. They cannot be
        // represented by the static scene cache because each one samples the
        // color attachment produced by its preceding siblings.
        if let renderScene, needsBackdropStencil {
            let planStart = DispatchTime.now().uptimeNanoseconds
            buildGlassPlanIfNeeded(
                for: renderScene,
                commandBuffer: commandBuffer,
                descriptor: descriptor,
                viewport: viewport,
                viewportSize: viewportSize,
                displayScale: displayScale,
                uniforms: uniforms,
                overlay: interactionOverlay
            )
            if pageTrace {
                let ms = Double(DispatchTime.now().uptimeNanoseconds - planStart) / 1_000_000
                print("[PagePerf] glass plan ms=\(String(format: "%.2f", ms)) operations=\(glassRenderOperations.count) segments=\(glassStaticSegments.count)")
            }
            let glassStart = DispatchTime.now().uptimeNanoseconds
            renderSceneWithRasterizedGlass(
                renderScene,
                commandBuffer: commandBuffer,
                sceneColorTexture: sceneColorTexture,
                depthStencilTexture: depthStencilTexture,
                viewport: viewport,
                backdropViewport: backdropViewport,
                viewportSize: viewportSize,
                displayScale: displayScale,
                uniforms: uniforms,
                overlay: interactionOverlay,
                completeRender: completeRender,
                targetTexture: targetTexture
            )
            perfGlassEncodeMs = Double(DispatchTime.now().uptimeNanoseconds - glassStart) / 1_000_000
            if pageTrace {
                let totalMs = Double(DispatchTime.now().uptimeNanoseconds - pageTraceStart) / 1_000_000
                print("[PagePerf] glass encode ms=\(String(format: "%.2f", perfGlassEncodeMs)) totalBeforeSubmitMs=\(String(format: "%.2f", totalMs)) auxBuffers=\(perfAuxiliaryCommandBuffers) passes=\(perfRenderPasses)")
            }
            addPerformanceHandler(
                to: commandBuffer,
                path: "glass",
                frame: perfFrameNumber,
                cpuEncodeMs: Double(DispatchTime.now().uptimeNanoseconds - cpuStart) / 1_000_000
            )
            frameWasSubmitted = true
            return commandBuffer
        }

        // Cached commands retain their stencil transitions and recorded
        // stencil depths, so artboard clips, masks, and Sketch ShapeGroups
        // can replay without revisiting the node tree. Effects remain live
        // because their intermediate resources come from frame-local Metal
        // passes. Backdrop effects have their own ordered render graph above.
        let staticICBEligible = backdropNodeIDs.isEmpty && !renderPacketsHaveNonCacheableEffects
        if let renderScene,
           staticICBEligible,
           !interactionOverlay.hasGeometryPreview,
           (staticGPUScenePageID != renderScene.pageID || staticGPUSceneRevision != renderScene.revision),
           !(staticGPUScenePageID == renderScene.pageID && staticGPUSceneFailedRevision == renderScene.revision) {
            let staticStart = DispatchTime.now().uptimeNanoseconds
            guard let captureEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                return nil
            }
            perfRenderPasses += 1
            captureEncoder.setRenderPipelineState(colorPipelineState)
            activePipelineState = colorPipelineState
            captureEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            cachedDraws.removeAll(keepingCapacity: true)
            isCapturingStaticScene = true
            staticCaptureStencilDepth = 0
            staticCaptureUsesEvenOddStencil = false
            activeCompiledWorldTransforms = compiledWorldTransforms
            drawRenderScene(
                in: captureEncoder,
                viewport: viewport,
                size: viewportSize,
                displayScale: displayScale,
                renderScene: renderScene,
                overlay: .empty,
                allowCulling: false,
                completeRender: true
            )
            activeCompiledWorldTransforms = nil
            flushGeometryBatch(in: captureEncoder)
            isCapturingStaticScene = false
            captureEncoder.endEncoding()
            staticGPUScene = makeStaticGPUScene()
            if staticGPUScene == nil {
                staticGPUSceneFailedRevision = renderScene.revision
                print("[MetalFrame] static GPU scene build failed revision=\(renderScene.revision)")
            } else {
                staticGPUSceneRevision = renderScene.revision
            }
            staticGPUScenePageID = renderScene.pageID
            cachedDraws.removeAll(keepingCapacity: true)
            if pageTrace {
                let ms = Double(DispatchTime.now().uptimeNanoseconds - staticStart) / 1_000_000
                print("[PagePerf] static scene capture ms=\(String(format: "%.2f", ms)) cached=\(staticGPUScene != nil)")
            }
        }

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return nil
        }
        perfRenderPasses += 1

        encoder.setRenderPipelineState(colorPipelineState)
        activePipelineState = colorPipelineState
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        drawBackground(in: encoder, viewport: viewport, size: viewportSize)
        drawGrid(in: encoder, viewport: viewport, size: viewportSize, displayScale: displayScale)
        if var staticGPUScene, !interactionOverlay.hasGeometryPreview {
            perfUsedStaticGPUScene = true
            didUseStaticGPUScene = true
            executeStaticGPUScene(&staticGPUScene, uniforms: uniforms, overlay: interactionOverlay, in: encoder)
            self.staticGPUScene = staticGPUScene
        } else {
            beginFrameVertexArena(commandBuffer: commandBuffer)
            // A geometry preview changes node bounds while the scene revision
            // is intentionally unchanged. The compiled world transform map
            // belongs to the pre-drag scene and contains the old bounds
            // centers (and therefore old rotation translations). Reusing it
            // here applies the stale transform on top of previewNode and can
            // move the preview opposite to the pointer or outside the frame.
            activeCompiledWorldTransforms = interactionOverlay.hasGeometryPreview
                ? nil
                : compiledWorldTransforms
            drawRenderScene(in: encoder, viewport: viewport, size: viewportSize,
                            displayScale: displayScale, renderScene: renderScene, overlay: interactionOverlay,
                            allowCulling: false, completeRender: true)
            activeCompiledWorldTransforms = nil
            flushGeometryBatch(in: encoder)
        }
        if interactionOverlay != .empty, staticGPUScene != nil {
            beginFrameVertexArena(commandBuffer: commandBuffer)
        }
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(0)
        drawInteractionOverlay(
            interactionOverlay,
            renderScene: renderScene,
            in: encoder,
            viewport: viewport,
            size: viewportSize,
            displayScale: displayScale
        )
        flushGeometryBatch(in: encoder)
        encoder.endEncoding()

        let resolvePass = MTLRenderPassDescriptor()
        resolvePass.colorAttachments[0].texture = targetTexture
        resolvePass.colorAttachments[0].loadAction = .clear
        resolvePass.colorAttachments[0].storeAction = .store
        resolvePass.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1)
        guard let resolveEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: resolvePass) else {
            return nil
        }
        perfRenderPasses += 1
        drawTextureCopyPass(
            source: sceneColorTexture,
            targetSize: SIMD2<Float>(Float(targetTexture.width), Float(targetTexture.height)),
            in: resolveEncoder
        )
        resolveEncoder.endEncoding()

        if pageTrace {
            let totalMs = Double(DispatchTime.now().uptimeNanoseconds - pageTraceStart) / 1_000_000
            print("[PagePerf] Metal normal totalBeforeSubmitMs=\(String(format: "%.2f", totalMs)) passes=\(perfRenderPasses) auxBuffers=\(perfAuxiliaryCommandBuffers)")
        }

        addPerformanceHandler(
            to: commandBuffer,
            path: "normal",
            frame: perfFrameNumber,
            cpuEncodeMs: Double(DispatchTime.now().uptimeNanoseconds - cpuStart) / 1_000_000
        )

        frameWasSubmitted = true
        return commandBuffer
    }

    private func addPerformanceHandler(
        to commandBuffer: MTLCommandBuffer,
        path: String,
        frame: Int,
        cpuEncodeMs: Double
    ) {
        // Sample completion callbacks so diagnostics do not become the
        // bottleneck being measured.
        guard frame.isMultiple(of: 10) else { return }
        let nodeVisits = perfNodeVisits
        let vertices = perfVertices
        let drawCalls = perfDrawCalls
        let auxiliaryCommandBuffers = perfAuxiliaryCommandBuffers
        let usedStaticGPUScene = perfUsedStaticGPUScene
        let renderPacketsRebuilt = perfRenderPacketsRebuilt
        let frameLimiterDrops = perfFrameLimiterDrops
        let flatPath = renderPacketsCanUseFlatPath
        let maskNodes = compiledMaskNodes
        let clipNodes = compiledClipNodes
        let scenePrepareMs = perfScenePrepareMs
        let textureAcquireMs = perfTextureAcquireMs
        let glassEncodeMs = perfGlassEncodeMs
        let backdropSourceMs = perfBackdropSourceMs
        let blurEncodeMs = perfBlurEncodeMs
        let renderPasses = perfRenderPasses
        let backdropCount = perfBackdropCount
        let blurPasses = perfBlurPasses
        let sceneTraversalSkipped = perfSceneTraversalSkipped
        let perfState = "packetsRebuilt=\(renderPacketsRebuilt) sceneTraversalSkipped=\(sceneTraversalSkipped) limiterDrops=\(frameLimiterDrops)"
        commandBuffer.addCompletedHandler { buffer in
            print("[CanvasPerfState] frame=\(frame) \(perfState)")
            let gpuMs = buffer.gpuEndTime > buffer.gpuStartTime
                ? (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
                : 0
            print("[CanvasPerf] frame=\(frame) path=\(path) cpuEncodeMs=\(String(format: "%.2f", cpuEncodeMs)) gpuMs=\(String(format: "%.2f", gpuMs)) scenePrepareMs=\(String(format: "%.2f", scenePrepareMs)) textureAcquireMs=\(String(format: "%.2f", textureAcquireMs)) glassEncodeMs=\(String(format: "%.2f", glassEncodeMs)) backdropSourceMs=\(String(format: "%.2f", backdropSourceMs)) blurEncodeMs=\(String(format: "%.2f", blurEncodeMs)) renderPasses=\(renderPasses) backdropCount=\(backdropCount) blurPasses=\(blurPasses) nodeVisits=\(nodeVisits) vertices=\(vertices) drawCalls=\(drawCalls) auxCommandBuffers=\(auxiliaryCommandBuffers) staticGPUScene=\(usedStaticGPUScene) flatPath=\(flatPath) maskNodes=\(maskNodes) clipNodes=\(clipNodes) status=\(buffer.status.rawValue)")
            print("[CanvasPerfCache] frame=\(frame) sceneTraversalSkipped=\(sceneTraversalSkipped) commandCache=\(usedStaticGPUScene)")
        }
    }

    private func containsBackdropEffect(in nodes: [RenderNode]) -> Bool {
        nodes.contains { node in
            node.effects.contains(where: { $0.enabled && $0.kind.isBackdropEffect })
                || containsBackdropEffect(in: node.children)
        }
    }

    private func rebuildBackdropPlan(for renderScene: RenderScene) {
        guard backdropPlanRevision != renderScene.revision
                || backdropPlanPageID != renderScene.pageID else { return }

        backdropNodeIDs.removeAll(keepingCapacity: true)
        backdropSubtreeNodeIDs.removeAll(keepingCapacity: true)

        func visit(_ node: RenderNode) -> Bool {
            let ownBackdrop = node.effects.contains { $0.enabled && $0.kind.isBackdropEffect }
            let childBackdrop = node.children.reduce(false) { result, child in
                visit(child) || result
            }
            if ownBackdrop {
                backdropNodeIDs.insert(node.id)
            }
            if ownBackdrop || childBackdrop {
                backdropSubtreeNodeIDs.insert(node.id)
            }
#if DEBUG
            if Self.verboseTraceEnabled {
                let lowerName = node.name.lowercased()
                if ownBackdrop || lowerName.contains("box") || lowerName.contains("bg") ||
                    lowerName.contains("glass") || lowerName.contains("dept") || lowerName.contains("relate") {
                    backdropTraceNodes.append((node.name, node.bounds, node.transform, ownBackdrop))
                    print("[BackdropTrace] sceneNode name=\(node.name) " +
                          "bounds=(\(node.bounds.minX),\(node.bounds.minY),\(node.bounds.maxX),\(node.bounds.maxY)) " +
                          "transform.translation=(\(node.transform.translation.x),\(node.transform.translation.y)) " +
                          "scale=(\(node.transform.scale.width),\(node.transform.scale.height)) " +
                          "rotation=\(node.transform.rotation) backdrop=\(ownBackdrop)")
                }
            }
#endif
            return ownBackdrop || childBackdrop
        }

        for node in renderScene.rootNodes {
            _ = visit(node)
        }
        backdropPlanRevision = renderScene.revision
        backdropPlanPageID = renderScene.pageID
    }

    private func drawBackdropForeground(
        in nodes: [RenderNode],
        ancestry: [RenderNode],
        encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        overlay: CanvasMetalInteractionOverlay,
        allowCulling: Bool,
        completeRender: Bool
    ) {
        for node in nodes where node.visibility {
            let displayNode = previewNode(for: node, ancestry: ancestry, overlay: overlay)
            let nodeHasBackdrop = displayNode.effects.contains { $0.enabled && $0.kind.isBackdropEffect }
            if nodeHasBackdrop {
                for child in displayNode.children {
                    drawNodeTree(
                        child,
                        ancestry: ancestry + [displayNode],
                        clipDepth: 0,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale,
                        overlay: overlay,
                        backdropOnly: false,
                        allowCulling: allowCulling,
                        completeRender: completeRender
                    )
                }
            } else {
                drawBackdropForeground(
                    in: displayNode.children,
                    ancestry: ancestry + [displayNode],
                    encoder: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale,
                    overlay: overlay,
                    allowCulling: allowCulling,
                    completeRender: completeRender
                )
            }
        }
    }

    // Render glass as an ordered raster operation. Each backdrop samples the
    // color attachment produced by the nodes before it, then the same
    // attachment is loaded again for the nodes that follow it.
    private func buildGlassPlanIfNeeded(
        for renderScene: RenderScene,
        commandBuffer: MTLCommandBuffer,
        descriptor: MTLRenderPassDescriptor,
        viewport: CanvasViewport,
        viewportSize: SIMD2<Float>,
        displayScale: SIMD2<Float>,
        uniforms: Uniforms,
        overlay: CanvasMetalInteractionOverlay
    ) {
        let geometryPreview = overlay.hasGeometryPreview
        guard geometryPreview || glassPlanRevision != renderScene.revision || glassPlanPageID != renderScene.pageID else {
            return
        }

        var operations: [PendingGlassOperation] = []
        var segment: [GlassSegmentEntry] = []

        func flushSegment() {
            guard !segment.isEmpty else { return }
            operations.append(.staticSegment(segment))
            segment.removeAll(keepingCapacity: true)
        }

        @discardableResult
        func visit(_ nodes: [RenderNode], ancestry: [RenderNode]) -> Bool {
            var subtreeHasBackdrop = false
            for node in nodes where node.visibility {
                let hasOwnBackdrop = backdropNodeIDs.contains(node.id)
                let hasBackdropChild = node.children.contains {
                    backdropSubtreeNodeIDs.contains($0.id)
                }
                subtreeHasBackdrop = hasOwnBackdrop || hasBackdropChild || subtreeHasBackdrop

                if hasOwnBackdrop {
                    flushSegment()
                    operations.append(.backdrop(
                        node: previewNode(for: node, ancestry: ancestry, overlay: overlay),
                        ancestry: previewNodesForAncestry(ancestry, overlay: overlay)
                    ))
                    let displayedNode = previewNode(for: node, ancestry: ancestry, overlay: overlay)
                    _ = visit(node.children, ancestry: ancestry + [displayedNode])
                } else if hasBackdropChild {
                    segment.append(GlassSegmentEntry(
                        node: previewNode(for: node, ancestry: ancestry, overlay: overlay),
                        ancestry: previewNodesForAncestry(ancestry, overlay: overlay),
                        drawChildren: false
                    ))
                    let displayedNode = previewNode(for: node, ancestry: ancestry, overlay: overlay)
                    _ = visit(node.children, ancestry: ancestry + [displayedNode])
                } else {
                    segment.append(GlassSegmentEntry(
                        node: previewNode(for: node, ancestry: ancestry, overlay: overlay),
                        ancestry: previewNodesForAncestry(ancestry, overlay: overlay),
                        drawChildren: true
                    ))
                }
            }
            return subtreeHasBackdrop
        }

        _ = visit(renderScene.rootNodes, ancestry: [])
        flushSegment()

#if DEBUG
        if Self.verboseTraceEnabled {
        let plannedOperationSummary = operations.enumerated().map { index, operation in
            switch operation {
            case .staticSegment(let entries):
                let names = entries.map { $0.node.name }.joined(separator: ",")
                return "\(index):static[\(names)]"
            case .backdrop(let node, _):
                return "\(index):backdrop[\(node.name)]"
            }
        }.joined(separator: " | ")
        print("[GlassPlanTrace] operations=\(plannedOperationSummary)")
        }
#endif

        var capturedSegments: [StaticGPUScene] = []
        var capturedOperations: [GlassRenderOperation] = []
        capturedOperations.reserveCapacity(operations.count)
        let previousSegments = glassStaticSegments

        func containsPendingGeometry(_ node: RenderNode) -> Bool {
            if overlay.pendingBoundsByNodeID[node.id] != nil
                || overlay.pendingPathByNodeID[node.id] != nil {
                return true
            }
            return node.children.contains(where: containsPendingGeometry)
        }

        func operationNeedsPreview(_ operation: PendingGlassOperation) -> Bool {
            switch operation {
            case .staticSegment(let entries):
                return entries.contains { entry in
                    containsPendingGeometry(entry.node)
                        || entry.ancestry.contains(where: containsPendingGeometry)
                }
            case .backdrop(let node, let ancestry):
                return containsPendingGeometry(node)
                    || ancestry.contains(where: containsPendingGeometry)
            }
        }

        func captureStaticScene(
            entries: [GlassSegmentEntry],
            backdropSource: BackdropSource? = nil
        ) -> StaticGPUScene? {
            cachedDraws.removeAll(keepingCapacity: true)
            isCapturingStaticScene = true
            staticCaptureStencilDepth = 0
            activeCompiledWorldTransforms = geometryPreview ? nil : compiledWorldTransforms
            defer {
                activeCompiledWorldTransforms = nil
                isCapturingStaticScene = false
            }
            guard let captureEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                return nil
            }
            perfRenderPasses += 1
            captureEncoder.setRenderPipelineState(colorPipelineState)
            activePipelineState = colorPipelineState
            var captureUniforms = uniforms
            captureEncoder.setVertexBytes(&captureUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            for entry in entries {
                // Glass planning can capture a descendant as an independent
                // static segment. Replaying only the descendant would lose
                // the stencil scopes supplied by its ancestor artboards, so
                // content positioned outside an artboard would leak into the
                // canvas. Recreate every clipping ancestor around this
                // segment; the normal tree path still owns its own scopes.
                var segmentClipScopes: [(node: RenderNode, transformChain: [RenderNode])] = []
                for index in entry.ancestry.indices {
                    let ancestor = entry.ancestry[index]
                    guard shouldClipChildren(of: ancestor),
                          clipMesh(for: ancestor) != nil else { continue }
                    segmentClipScopes.append((
                        node: ancestor,
                        transformChain: Array(entry.ancestry.prefix(index + 1))
                    ))
                }

                // A clipping mask is serialized as a preceding sibling, not
                // as an ancestor. Glass planning may put that mask and the
                // masked content in different static segments. Re-open every
                // active preceding mask for this segment so the mask's scope
                // survives the segmentation boundary.
                func appendPrecedingMasks(
                    in parent: RenderNode,
                    child: RenderNode,
                    parentTransformChain: [RenderNode]
                ) {
                    guard let childIndex = parent.children.firstIndex(where: { $0.id == child.id }) else { return }
                    for sibling in parent.children[..<childIndex] where sibling.visibility && sibling.isMask {
                        segmentClipScopes.append((
                            node: sibling,
                            transformChain: parentTransformChain + [sibling]
                        ))
                    }
                }

                if entry.ancestry.count > 1 {
                    for index in 1..<entry.ancestry.count {
                        appendPrecedingMasks(
                            in: entry.ancestry[index - 1],
                            child: entry.ancestry[index],
                            parentTransformChain: Array(entry.ancestry.prefix(index))
                        )
                    }
                }
                if let parent = entry.ancestry.last {
                    appendPrecedingMasks(
                        in: parent,
                        child: entry.node,
                        parentTransformChain: entry.ancestry
                    )
                }

                for (index, scope) in segmentClipScopes.enumerated() {
                    guard let clipMesh = clipMesh(for: scope.node) else { continue }
                    drawMeshToStencil(
                        clipMesh,
                        transformChain: scope.transformChain,
                        stencilDepth: index,
                        mode: .increment,
                        in: captureEncoder,
                        viewport: viewport,
                        pixelScale: displayScale
                    )
                }
                drawNodeSequence(
                    [entry.node],
                    ancestry: entry.ancestry,
                    clipDepth: segmentClipScopes.count,
                    in: captureEncoder,
                    viewport: viewport,
                    pixelScale: displayScale,
                    overlay: overlay,
                    backdropSource: backdropSource,
                    drawChildren: entry.drawChildren,
                    allowCulling: false,
                    completeRender: true
                )
                for (index, scope) in segmentClipScopes.enumerated().reversed() {
                    guard let clipMesh = clipMesh(for: scope.node) else { continue }
                    drawMeshToStencil(
                        clipMesh,
                        transformChain: scope.transformChain,
                        stencilDepth: index,
                        mode: .decrement,
                        in: captureEncoder,
                        viewport: viewport,
                        pixelScale: displayScale
                    )
                }
            }
            flushGeometryBatch(in: captureEncoder)
            captureEncoder.endEncoding()
#if DEBUG
            if Self.verboseTraceEnabled {
            let cachedDrawSummary = cachedDraws.enumerated().map { index, draw in
                switch draw {
                case .color(let value):
                    return "\(index):color(vertices=\(value.vertices.count))"
                case .radialGradient(let value):
                    return "\(index):radial(vertices=\(value.vertices.count))"
                case .texture(let value):
                    return "\(index):texture(vertices=\(value.vertices.count),backdrop=\(value.uniforms.backdropMode > 0.5))"
                case .shadow(let value):
                    return "\(index):shadow(vertices=\(value.vertices.count),alpha=\(value.uniforms.color.w))"
                case .stencil(_, let mode, let depth):
                    return "\(index):stencil(mode=\(mode),depth=\(depth))"
                }
            }.joined(separator: " | ")
            print("[GlassPlanTrace] capture draws=\(cachedDrawSummary)")
            }
#endif
            return makeStaticGPUScene()
        }

        for (operationIndex, operation) in operations.enumerated() {
            if geometryPreview,
               !operationNeedsPreview(operation),
               operationIndex < previousSegments.count {
                capturedSegments.append(previousSegments[operationIndex])
                capturedOperations.append(.staticSegment(capturedSegments.count - 1))
                continue
            }
            var staticSegment: StaticGPUScene?
            switch operation {
            case .staticSegment(let entries):
                staticSegment = captureStaticScene(entries: entries)
            case .backdrop(let node, let ancestry):
                guard let placeholder = makeBackdropPlaceholderTexture() else {
                    invalidateGlassPlan()
                    return
                }
                staticSegment = captureStaticScene(
                    entries: [GlassSegmentEntry(node: node, ancestry: ancestry, drawChildren: false)],
                    backdropSource: BackdropSource(texture: placeholder, viewport: viewport)
                )
                staticSegment?.backdropBlurRadius = node.effects.first(where: {
                    $0.enabled && $0.kind.isBackdropEffect
                })?.blur
            }
            guard let staticSegment else {
                invalidateGlassPlan()
                return
            }
#if DEBUG
            if Self.verboseTraceEnabled {
                print("[GlassPlanTrace] captured operation=\(capturedOperations.count) " +
                      "drawStates=\(staticSegment.states.count) resources=\(staticSegment.resources.count)")
            }
#endif
            capturedSegments.append(staticSegment)
            capturedOperations.append(.staticSegment(capturedSegments.count - 1))
        }
        // The operation order remains the source of truth. Static segments
        // carry their captured command-cache index, so replay never rebuilds
        // node geometry or has to infer a segment from array position.
        glassRenderOperations = capturedOperations
        glassStaticSegments = capturedSegments
        if !geometryPreview || glassLabelScene == nil {
            cachedDraws.removeAll(keepingCapacity: true)
            isCapturingStaticScene = true
            staticCaptureStencilDepth = 0
            activeCompiledWorldTransforms = compiledWorldTransforms
            guard let labelEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                activeCompiledWorldTransforms = nil
                isCapturingStaticScene = false
                invalidateGlassPlan()
                return
            }
            perfRenderPasses += 1
            labelEncoder.setRenderPipelineState(colorPipelineState)
            activePipelineState = colorPipelineState
            var labelUniforms = uniforms
            labelEncoder.setVertexBytes(&labelUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            drawCanvasNodeLabels(
                for: renderScene.rootNodes,
                in: labelEncoder,
                viewport: viewport,
                pixelScale: displayScale
            )
            flushGeometryBatch(in: labelEncoder)
            labelEncoder.endEncoding()
            activeCompiledWorldTransforms = nil
            isCapturingStaticScene = false
            guard let labelScene = makeStaticGPUScene() else {
                invalidateGlassPlan()
                return
            }
            glassLabelScene = labelScene
        }
        if geometryPreview {
            // These command segments contain preview geometry only. Force a
            // clean baseline plan after mouse-up instead of treating them as
            // the scene-revision cache.
            glassPlanRevision = nil
            glassPlanPageID = nil
        } else {
            glassPlanRevision = renderScene.revision
            glassPlanPageID = renderScene.pageID
        }
        cachedDraws.removeAll(keepingCapacity: true)
    }

    private func renderSceneWithRasterizedGlass(
        _ renderScene: RenderScene,
        commandBuffer: MTLCommandBuffer,
        sceneColorTexture: MTLTexture,
        depthStencilTexture: MTLTexture,
        viewport: CanvasViewport,
        backdropViewport: CanvasViewport,
        viewportSize: SIMD2<Float>,
        displayScale: SIMD2<Float>,
        uniforms: Uniforms,
        overlay: CanvasMetalInteractionOverlay,
        completeRender: Bool,
        targetTexture: MTLTexture
    ) {
        var frameUniforms = uniforms
        func makePass(loadColor: MTLLoadAction, loadDepth: MTLLoadAction, loadStencil: MTLLoadAction) -> MTLRenderPassDescriptor {
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = sceneColorTexture
            descriptor.colorAttachments[0].loadAction = loadColor
            descriptor.colorAttachments[0].storeAction = .store
            descriptor.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1)
            descriptor.depthAttachment.texture = depthStencilTexture
            descriptor.depthAttachment.loadAction = loadDepth
            descriptor.depthAttachment.storeAction = .store
            descriptor.depthAttachment.clearDepth = 1
            descriptor.stencilAttachment.texture = depthStencilTexture
            descriptor.stencilAttachment.loadAction = loadStencil
            descriptor.stencilAttachment.storeAction = .store
            descriptor.stencilAttachment.clearStencil = 0
            return descriptor
        }

        guard var encoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: makePass(loadColor: .clear, loadDepth: .clear, loadStencil: .clear)
        ) else { return }
        perfRenderPasses += 1
        encoder.setRenderPipelineState(colorPipelineState)
        activePipelineState = colorPipelineState
        encoder.setVertexBytes(&frameUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(0)
        drawBackground(in: encoder, viewport: viewport, size: viewportSize)
        drawGrid(in: encoder, viewport: viewport, size: viewportSize, displayScale: displayScale)
        // The ordered path changes encoders between nodes. Keep the original
        // traversal state active so each node reinstalls its own stencil and
        // transform state instead of relying on the flat-path cache.
        activeCompiledWorldTransforms = nil

        let pixelScale = displayScale

        for operation in glassRenderOperations {
            switch operation {
            case .staticSegment(let staticSegmentIndex):
                guard staticSegmentIndex < glassStaticSegments.count else { return }
                flushGeometryBatch(in: encoder)
                var staticSegment = glassStaticSegments[staticSegmentIndex]
                var currentBackdropTexture: MTLTexture?
                if let backdropRadius = staticSegment.backdropBlurRadius {
                    perfBackdropCount += 1
                    encoder.endEncoding()

                    // These calls only encode GPU blit/render passes. No
                    // scene pixels are read by the CPU and no CPU blur or
                    // compositing is performed.
                    let backdropStart = DispatchTime.now().uptimeNanoseconds
                    guard let backdropSource = makeBackdropSource(
                        sceneTexture: sceneColorTexture,
                        viewport: backdropViewport,
                        commandBuffer: commandBuffer
                    ),
                    let blurredTexture = makeBlurredBackdropTexture(
                        from: backdropSource.texture,
                        radius: backdropRadius,
                        pixelScale: pixelScale,
                        commandBuffer: commandBuffer
                    ),
                    let glassEncoder = commandBuffer.makeRenderCommandEncoder(
                        descriptor: makePass(loadColor: .load, loadDepth: .load, loadStencil: .load)
                    ) else { return }
#if DEBUG
                    if Self.verboseTraceEnabled {
                        print("[BackdropTrace] pass frame=\(backdropTraceFrame) " +
                              "sceneTexture=(\(sceneColorTexture.width),\(sceneColorTexture.height)) " +
                              "sourceTexture=(\(backdropSource.texture.width),\(backdropSource.texture.height)) " +
                              "blurredTexture=(\(blurredTexture.width),\(blurredTexture.height)) " +
                              "sourceViewportOrigin=(\(backdropSource.viewport.origin.x),\(backdropSource.viewport.origin.y)) " +
                              "sourceViewportSize=(\(backdropSource.viewport.viewportSize.width),\(backdropSource.viewport.viewportSize.height)) " +
                              "radius=\(backdropRadius)")
                    }
#endif
                    perfBackdropSourceMs += Double(DispatchTime.now().uptimeNanoseconds - backdropStart) / 1_000_000
                    perfRenderPasses += 1
                    encoder = glassEncoder
                    activePipelineState = nil
                    encoder.setVertexBytes(&frameUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                    currentBackdropTexture = blurredTexture
                }
                perfUsedStaticGPUScene = true
                executeStaticGPUScene(
                    &staticSegment,
                    uniforms: frameUniforms,
                    overlay: .empty,
                    backdropTexture: currentBackdropTexture,
                    in: encoder
                )
                glassStaticSegments[staticSegmentIndex] = staticSegment
            }
        }

        flushGeometryBatch(in: encoder)
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(0)
        if var glassLabelScene {
            flushGeometryBatch(in: encoder)
            executeStaticGPUScene(
                &glassLabelScene,
                uniforms: frameUniforms,
                overlay: .empty,
                in: encoder
            )
            self.glassLabelScene = glassLabelScene
        }
        drawInteractionOverlay(
            overlay, renderScene: renderScene, in: encoder,
            viewport: viewport, size: viewportSize, displayScale: displayScale
        )
        flushGeometryBatch(in: encoder)
        activeCompiledWorldTransforms = nil
        encoder.endEncoding()

        let finalPass = MTLRenderPassDescriptor()
        finalPass.colorAttachments[0].texture = targetTexture
        finalPass.colorAttachments[0].loadAction = .clear
        finalPass.colorAttachments[0].storeAction = .store
        finalPass.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1)
        guard let finalEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPass) else { return }
        perfRenderPasses += 1
        drawTextureCopyPass(
            source: sceneColorTexture,
            targetSize: SIMD2<Float>(Float(targetTexture.width), Float(targetTexture.height)),
            in: finalEncoder
        )
        finalEncoder.endEncoding()
    }

    private func drawTextureCopyPass(
        source: MTLTexture,
        targetSize: SIMD2<Float>,
        in encoder: MTLRenderCommandEncoder
    ) {
        var uniforms = Uniforms(viewportSize: targetSize)
        encoder.setRenderPipelineState(copyTexturePipelineState)
        encoder.setVertexBuffer(textureQuadBuffer, offset: 0, index: 0)
        withUnsafePointer(to: &uniforms) { uniformsPointer in
            encoder.setVertexBytes(
                uniformsPointer,
                length: MemoryLayout<Uniforms>.stride,
                index: 1
            )
        }
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(samplerState, index: 1)
        encoder.useResource(source, usage: .read, stages: .fragment)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func makeSceneColorTexture(size: CGSize) -> MTLTexture? {
        let maxTextureDimension = 16_384
        let width = min(max(Int(size.width.rounded(.up)), 1), maxTextureDimension)
        let height = min(max(Int(size.height.rounded(.up)), 1), maxTextureDimension)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        return device.makeTexture(descriptor: descriptor)
    }

    private func makeTransientTexture(
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat,
        usage: MTLTextureUsage,
        commandBuffer: MTLCommandBuffer
    ) -> MTLTexture? {
        // Keep every transient allocation behind the same device capability
        // gate. Callers can then abort the current Metal pass cleanly instead
        // of letting MTLTextureDescriptor assert inside Metal.
        guard width > 0, height > 0,
              width <= 16_384, height <= 16_384 else {
            print("[MetalTexture] rejected transient texture \(width)x\(height) (maximum 16384)")
            return nil
        }
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] transient begin format=\(pixelFormat.rawValue) size=\(width)x\(height) usage=\(usage.rawValue)")
        }
        guard let lease = transientTexturePool.acquire(
            device: device,
            width: width,
            height: height,
            pixelFormat: pixelFormat,
            usage: usage
        ) else {
            return nil
        }
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] transient ready format=\(pixelFormat.rawValue) size=\(width)x\(height)")
        }
        commandBuffer.addCompletedHandler { _ in
            lease.release()
        }
        return lease.texture
    }

    private func makeBackdropTexture(
        size: CGSize,
        commandBuffer: MTLCommandBuffer
    ) -> MTLTexture? {
        makeTransientTexture(
            width: max(Int(size.width.rounded(.up)), 1),
            height: max(Int(size.height.rounded(.up)), 1),
            pixelFormat: .bgra8Unorm,
            usage: [.renderTarget, .shaderRead],
            commandBuffer: commandBuffer
        )
    }

    private func makeBackdropPlaceholderTexture() -> MTLTexture? {
        if let backdropPlaceholderTexture {
            return backdropPlaceholderTexture
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        var pixel: [UInt8] = [0, 0, 0, 255]
        texture.replace(
            region: MTLRegionMake2D(0, 0, 1, 1),
            mipmapLevel: 0,
            withBytes: &pixel,
            bytesPerRow: 4
        )
        backdropPlaceholderTexture = texture
        return texture
    }

    private func makeBackdropSource(
        sceneTexture: MTLTexture,
        viewport: CanvasViewport,
        commandBuffer: MTLCommandBuffer
    ) -> BackdropSource? {
        // This source is deliberately command-buffer-local. The static scene
        // cache retains geometry and argument buffers only; it never retains
        // backdrop pixels from an earlier frame.
        guard let source = makeTransientTexture(
            width: sceneTexture.width,
            height: sceneTexture.height,
            pixelFormat: .bgra8Unorm,
            usage: [.shaderRead, .shaderWrite],
            commandBuffer: commandBuffer
        ), let blit = commandBuffer.makeBlitCommandEncoder() else {
            return nil
        }
        source.label = "Glass Backdrop Source (Current Command Buffer)"
        blit.label = "Glass Backdrop Source Copy (GPU)"
        blit.copy(
            from: sceneTexture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: sceneTexture.width, height: sceneTexture.height, depth: 1),
            to: source,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()
        return BackdropSource(texture: source, viewport: viewport)
    }

    private func makeBlurredBackdropTexture(
        from source: MTLTexture,
        radius: Double,
        pixelScale: SIMD2<Float>,
        commandBuffer: MTLCommandBuffer
    ) -> MTLTexture? {
        let blurStart = DispatchTime.now().uptimeNanoseconds
        guard let blurredBackdropTexture = makeTransientTexture(
            width: source.width,
            height: source.height,
            pixelFormat: .bgra8Unorm,
            // MPSImageGaussianBlur writes through a compute kernel.
            usage: [.shaderRead, .shaderWrite],
            commandBuffer: commandBuffer
        ) else { return nil }
        blurredBackdropTexture.label = "Glass Backdrop Gaussian Blur (Current Command Buffer)"
        return encodeGaussianBackdropBlur(
            source: source,
            blurred: blurredBackdropTexture,
            radius: radius,
            pixelScale: pixelScale,
            commandBuffer: commandBuffer,
            blurStart: blurStart
        )
    }

    private func encodeGaussianBackdropBlur(
        source: MTLTexture,
        blurred: MTLTexture,
        radius: Double,
        pixelScale: SIMD2<Float>,
        commandBuffer: MTLCommandBuffer,
        blurStart: UInt64
    ) -> MTLTexture? {
        guard source.width == blurred.width,
              source.height == blurred.height else {
            return nil
        }

        // Sketch serializes the Background/Glass amount as a blur radius.
        // Convert document points to device pixels here, while preserving the
        // imported value itself. MPSImageGaussianBlur performs the actual
        // Gaussian convolution on the GPU and encodes directly into this
        // frame's command buffer.
        // Sketch's blur radius is a visual radius, not the Gaussian sigma
        // consumed by MPS. Use the same radius-to-sigma conversion as the
        // renderer's other blur path, then convert document points to device
        // pixels exactly once.
        let visualRadius = max(radius, 0)
        let sigma = Float((visualRadius > 0 ? (0.57735 * visualRadius + 0.5) : 0)
            * Double(max(pixelScale.x, pixelScale.y)))
        guard sigma > 0 else {
            return source
        }
        let gaussianBlur = MPSImageGaussianBlur(device: device, sigma: sigma)
        // A backdrop at the drawable edge must extend the nearest scene
        // pixels while the kernel reaches outside the source rectangle.
        // MPS' zero border would otherwise introduce a black strip into the
        // blurred glass when the canvas is panned against an edge.
        gaussianBlur.edgeMode = .clamp
        gaussianBlur.encode(
            commandBuffer: commandBuffer,
            sourceTexture: source,
            destinationTexture: blurred
        )
        perfBlurPasses += 1
        perfBlurEncodeMs += Double(DispatchTime.now().uptimeNanoseconds - blurStart) / 1_000_000
        return blurred
    }

    private func drawBlurPass(
        source: MTLTexture,
        targetSize: SIMD2<Float>,
        texelStep: SIMD2<Float>,
        radius: Double,
        pipeline: MTLRenderPipelineState,
        in encoder: MTLRenderCommandEncoder
    ) {
        var cameraUniforms = Uniforms(viewportSize: targetSize)
        var blurUniforms = BlurUniforms(texelStep: texelStep, radius: radius)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(textureQuadBuffer, offset: 0, index: 0)
        withUnsafePointer(to: &cameraUniforms) { cameraPointer in
            encoder.setVertexBytes(
                cameraPointer,
                length: MemoryLayout<Uniforms>.stride,
                index: 1
            )
        }
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(samplerState, index: 1)
        withUnsafePointer(to: &blurUniforms) { blurPointer in
            encoder.setFragmentBytes(
                blurPointer,
                length: MemoryLayout<BlurUniforms>.stride,
                index: 2
            )
        }
        encoder.useResource(source, usage: .read, stages: .fragment)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func makeStaticGPUScene() -> StaticGPUScene? {
        guard !cachedDraws.isEmpty else {
            print("[MetalFrame] static GPU scene build failed: no cached draws")
            return nil
        }
        var colorVertices: [Vertex] = []
        var textureVertices: [TextureVertex] = []
        for draw in cachedDraws {
            switch draw {
            case .color(let draw): colorVertices.append(contentsOf: draw.vertices)
            case .radialGradient(let draw): colorVertices.append(contentsOf: draw.vertices)
            case .texture(let draw): textureVertices.append(contentsOf: draw.vertices)
            case .shadow(let draw): textureVertices.append(contentsOf: draw.vertices)
            case .stencil(let vertices, _, _): colorVertices.append(contentsOf: vertices)
            }
        }
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] static vertex buffer begin colorVertices=\(colorVertices.count) textureVertices=\(textureVertices.count)")
        }
        guard let vertexBuffer = device.makeBuffer(bytes: colorVertices,
                                                   length: max(1, colorVertices.count * MemoryLayout<Vertex>.stride),
                                                   options: .storageModeShared) else {
            print("[MetalFrame] static GPU scene build failed: color vertex buffer")
            return nil
        }
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] static vertex buffer ready")
        }
        let textureVertexBuffer = textureVertices.isEmpty ? nil : device.makeBuffer(
            bytes: textureVertices,
            length: textureVertices.count * MemoryLayout<TextureVertex>.stride,
            options: .storageModeShared
        )
        let descriptor = MTLIndirectCommandBufferDescriptor()
        descriptor.commandTypes = .draw
        descriptor.inheritPipelineState = false
        descriptor.inheritBuffers = false
        descriptor.maxVertexBufferBindCount = 2
        descriptor.maxFragmentBufferBindCount = 2
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] indirect command buffer begin commands=\(cachedDraws.count)")
        }
        guard let indirectBuffer = device.makeIndirectCommandBuffer(
            descriptor: descriptor, maxCommandCount: cachedDraws.count, options: .storageModeShared),
              let cameraUniformBuffer = device.makeBuffer(
                length: MemoryLayout<Uniforms>.stride,
                options: .storageModeShared
              ) else {
            print("[MetalFrame] static GPU scene build failed: indirect buffer commands=\(cachedDraws.count)")
            return nil
        }
        if Self.verboseTraceEnabled {
            print("[MetalResourceTrace] indirect command buffer ready commands=\(cachedDraws.count)")
        }

        var textureOffset = 0
        var colorOffset = 0
        var textureUniformBuffers = Array<MTLBuffer?>(repeating: nil, count: cachedDraws.count)
        var argumentBuffers = Array<MTLBuffer?>(repeating: nil, count: cachedDraws.count)
        var backdropArgumentBuffers: [MTLBuffer] = []
        var states: [CachedCommandState] = []
        var radialGradientUniformBuffers = Array<MTLBuffer?>(repeating: nil, count: cachedDraws.count)
        var radialGradientTargets: [(NodeID, Int)?] = Array(repeating: nil, count: cachedDraws.count)
        var resources: [any MTLResource] = [vertexBuffer, cameraUniformBuffer]
        if let textureVertexBuffer { resources.append(textureVertexBuffer) }
        for (index, draw) in cachedDraws.enumerated() {
            let command = indirectBuffer.indirectRenderCommandAt(index)
            command.setVertexBuffer(cameraUniformBuffer, offset: 0, at: 1)
            switch draw {
            case .color(let draw):
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(vertexBuffer, offset: colorOffset * MemoryLayout<Vertex>.stride, at: 0)
                command.drawPrimitives(draw.primitive, vertexStart: 0, vertexCount: draw.vertices.count,
                                       instanceCount: 1, baseInstance: 0)
                colorOffset += draw.vertices.count
                states.append(.content(draw.stencilDepth, draw.usesEvenOddStencil))
            case .radialGradient(let draw):
                guard let uniformBuffer = device.makeBuffer(
                    bytes: [draw.uniforms],
                    length: MemoryLayout<RadialGradientUniforms>.stride,
                    options: .storageModeShared
                ) else {
                    print("[MetalFrame] static GPU scene build failed: radial gradient command index=\(index)")
                    return nil
                }
                resources.append(uniformBuffer)
                radialGradientUniformBuffers[index] = uniformBuffer
                radialGradientTargets[index] = (draw.nodeID, draw.fillIndex)
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(vertexBuffer, offset: colorOffset * MemoryLayout<Vertex>.stride, at: 0)
                command.setFragmentBuffer(uniformBuffer, offset: 0, at: 0)
                command.drawPrimitives(draw.primitive, vertexStart: 0, vertexCount: draw.vertices.count,
                                       instanceCount: 1, baseInstance: 0)
                colorOffset += draw.vertices.count
                states.append(.content(draw.stencilDepth, draw.usesEvenOddStencil))
            case .stencil(let vertices, let mode, let depth):
                command.setRenderPipelineState(stencilPipelineState)
                command.setVertexBuffer(vertexBuffer, offset: colorOffset * MemoryLayout<Vertex>.stride, at: 0)
                command.drawPrimitives(.triangle, vertexStart: 0, vertexCount: vertices.count,
                                       instanceCount: 1, baseInstance: 0)
                colorOffset += vertices.count
                switch mode {
                case .increment: states.append(.stencilIncrement(depth))
                case .decrement: states.append(.stencilDecrement(depth))
                case .evenOddToggle: states.append(.stencilEvenOddToggle(depth))
                }
            case .texture(let draw):
                guard let textureVertexBuffer,
                      let uniformBuffer = device.makeBuffer(bytes: [draw.uniforms],
                          length: MemoryLayout<TextureUniforms>.stride, options: .storageModeShared),
                      let argumentBuffer = device.makeBuffer(length: textureArgumentEncoder.encodedLength,
                                                             options: .storageModeShared) else {
                    print("[MetalFrame] static GPU scene build failed: texture command index=\(index)")
                    return nil
                }
                let backdropFillBuffer: MTLBuffer?
                if draw.backdropFills.isEmpty {
                    backdropFillBuffer = nil
                } else {
                    guard let buffer = device.makeBuffer(
                        bytes: draw.backdropFills,
                        length: MemoryLayout<BackdropFill>.stride * draw.backdropFills.count,
                        options: .storageModeShared
                    ) else {
                        print("[MetalFrame] static GPU scene build failed: backdrop fill buffer index=\(index)")
                        return nil
                    }
                    backdropFillBuffer = buffer
                }
                textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                textureArgumentEncoder.setTexture(draw.texture, index: 0)
                textureArgumentEncoder.setSamplerState(samplerState, index: 1)
                textureArgumentEncoder.setSamplerState(patternSamplerState, index: 6)
                textureArgumentEncoder.setBuffer(uniformBuffer, offset: 0, index: 2)
                textureArgumentEncoder.setBuffer(backdropFillBuffer, offset: 0, index: 3)
                textureArgumentEncoder.setTexture(nil, index: 4)
                textureArgumentEncoder.setTexture(nil, index: 5)
                for (fillIndex, fillTexture) in draw.backdropFillTextures.prefix(2).enumerated() {
                    guard let fillTexture else { continue }
                    textureArgumentEncoder.setTexture(fillTexture, index: 4 + fillIndex)
                    resources.append(fillTexture)
                }
#if DEBUG
                if Self.verboseTraceEnabled && draw.uniforms.backdropMode > 0.5 {
                    let states = draw.backdropFillTextures.prefix(2).enumerated().map { index, texture in
                        let state = texture == nil ? "nil" : "bound"
                        return "\(index):\(state)"
                    }.joined(separator: ",")
                    print("[BackdropTrace] cachedMaterial fillTextures=[\(states)]")
                }
#endif
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(textureVertexBuffer, offset: textureOffset * MemoryLayout<TextureVertex>.stride, at: 0)
                command.setFragmentBuffer(argumentBuffer, offset: 0, at: 0)
                command.setFragmentBuffer(cameraUniformBuffer, offset: 0, at: 1)
                command.drawPrimitives(.triangleStrip, vertexStart: 0, vertexCount: draw.vertices.count,
                                       instanceCount: 1, baseInstance: 0)
                textureOffset += draw.vertices.count
                textureUniformBuffers[index] = uniformBuffer
                argumentBuffers[index] = argumentBuffer
                resources.append(contentsOf: [uniformBuffer, argumentBuffer, draw.texture])
                if let backdropFillBuffer {
                    resources.append(backdropFillBuffer)
                }
                if draw.uniforms.backdropMode > 0.5 {
                    backdropArgumentBuffers.append(argumentBuffer)
#if DEBUG
                    if Self.verboseTraceEnabled {
                        let minX = draw.vertices.map { $0.position.x }.min() ?? 0
                        let maxX = draw.vertices.map { $0.position.x }.max() ?? 0
                        let minY = draw.vertices.map { $0.position.y }.min() ?? 0
                        let maxY = draw.vertices.map { $0.position.y }.max() ?? 0
                        print("[BackdropTrace] cachedGlass index=\(index) " +
                              "documentBounds=(\(minX),\(minY))-(\(maxX),\(maxY)) " +
                              "vertexCount=\(draw.vertices.count)")
                    }
#endif
                }
                states.append(.texture(draw.stencilDepth, draw.usesEvenOddStencil))
            case .shadow(let draw):
                guard let textureVertexBuffer,
                      let uniformBuffer = device.makeBuffer(
                        bytes: [draw.uniforms],
                        length: MemoryLayout<ShadowUniforms>.stride,
                        options: .storageModeShared
                      ),
                      let argumentBuffer = device.makeBuffer(
                        length: shadowArgumentEncoder.encodedLength,
                        options: .storageModeShared
                      ) else {
                    print("[MetalFrame] static GPU scene build failed: shadow command index=\(index)")
                    return nil
                }
                shadowArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                shadowArgumentEncoder.setTexture(draw.mask, index: 0)
                shadowArgumentEncoder.setTexture(draw.blurredMask, index: 1)
                shadowArgumentEncoder.setSamplerState(samplerState, index: 2)
                shadowArgumentEncoder.setBuffer(uniformBuffer, offset: 0, index: 3)
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(
                    textureVertexBuffer,
                    offset: textureOffset * MemoryLayout<TextureVertex>.stride,
                    at: 0
                )
                command.setFragmentBuffer(argumentBuffer, offset: 0, at: 0)
                command.drawPrimitives(
                    .triangleStrip,
                    vertexStart: 0,
                    vertexCount: draw.vertices.count,
                    instanceCount: 1,
                    baseInstance: 0
                )
                textureOffset += draw.vertices.count
                textureUniformBuffers[index] = uniformBuffer
                argumentBuffers[index] = argumentBuffer
                resources.append(contentsOf: [uniformBuffer, argumentBuffer, draw.mask, draw.blurredMask])
                states.append(.content(draw.stencilDepth, false))
            }
        }
        return StaticGPUScene(indirectBuffer: indirectBuffer, vertexBuffer: vertexBuffer,
                              textureVertexBuffer: textureVertexBuffer,
                              textureUniformBuffers: textureUniformBuffers,
                              argumentBuffers: argumentBuffers,
                              backdropArgumentBuffers: backdropArgumentBuffers,
                              radialGradientUniformBuffers: radialGradientUniformBuffers,
                              radialGradientTargets: radialGradientTargets,
                              resources: resources,
                              cameraUniformBuffer: cameraUniformBuffer,
                              states: states,
                              backdropBlurRadius: nil)
    }

    private func executeStaticGPUScene(_ scene: inout StaticGPUScene, uniforms: Uniforms,
                                       overlay: CanvasMetalInteractionOverlay,
                                       backdropTexture: MTLTexture? = nil,
                                       backdropSource: BackdropSource? = nil,
                                       in encoder: MTLRenderCommandEncoder) {
        scene.cameraUniformBuffer.contents().bindMemory(to: Uniforms.self, capacity: 1).pointee = uniforms
        // Geometry, pipelines, and ICB draw commands remain cached. Only the
        // current command buffer's backdrop texture is rebound for Glass
        // argument buffers; no background pixels survive in the cache.
        if let backdropTexture {
            for argumentBuffer in scene.backdropArgumentBuffers {
                textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                textureArgumentEncoder.setTexture(backdropTexture, index: 0)
            }
            encoder.useResource(backdropTexture, usage: .read, stages: .fragment)
        }
        if let override = overlay.radialGradientOverride {
            for index in scene.radialGradientTargets.indices {
                guard scene.radialGradientTargets[index]?.0 == override.nodeID,
                      scene.radialGradientTargets[index]?.1 == override.fillIndex,
                      let buffer = scene.radialGradientUniformBuffers[index] else { continue }
                var radial = buffer.contents().bindMemory(to: RadialGradientUniforms.self, capacity: 1).pointee
                radial.gradientFrom = SIMD2<Float>(Float(override.gradient.fromX), Float(override.gradient.fromY))
                radial.gradientTo = SIMD2<Float>(Float(override.gradient.toX), Float(override.gradient.toY))
                radial.ellipseLength = Float(max(override.gradient.aspectRatio, 0.0001))
                buffer.contents().bindMemory(to: RadialGradientUniforms.self, capacity: 1).pointee = radial
            }
        }
        encoder.useResources(scene.resources, usage: .read, stages: [.vertex, .fragment])
        var start = 0
        var depth = 0
        var usesEvenOddStencil = false
        func execute(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            encoder.setDepthStencilState(usesEvenOddStencil ? evenOddContentStencilState : contentStencilState)
            encoder.setStencilReferenceValue(UInt32(max(depth, 0)) | (usesEvenOddStencil ? 0x80 : 0))
            encoder.executeCommandsInBuffer(scene.indirectBuffer, range: range)
        }
        for index in scene.states.indices {
            switch scene.states[index] {
            case .content(let value, let parity), .texture(let value, let parity):
                // Paint commands carry the exact depth recorded during
                // capture. A cached backdrop/shadow/symbol pass can occur
                // between mask transitions, so the enclosing depth cannot
                // be reconstructed safely from stencil commands alone.
                if value != depth || parity != usesEvenOddStencil {
                    execute(start..<index)
                    depth = max(value, 0)
                    usesEvenOddStencil = parity
                    start = index
                }
            case .stencilIncrement(let value):
                execute(start..<index); encoder.setDepthStencilState(maskIncrementStencilState)
                encoder.setStencilReferenceValue(UInt32(max(value, 0)))
                encoder.executeCommandsInBuffer(scene.indirectBuffer, range: index..<(index + 1))
                depth = value + 1; start = index + 1
            case .stencilDecrement(let value):
                execute(start..<index); encoder.setDepthStencilState(maskDecrementStencilState)
                // The mask region is at depth `value + 1` after its
                // increment pass. Compare against that depth before
                // decrementing it back to the enclosing depth.
                encoder.setStencilReferenceValue(UInt32(max(value + 1, 0)))
                encoder.executeCommandsInBuffer(scene.indirectBuffer, range: index..<(index + 1))
                // `value` is the enclosing stencil depth. The decrement
                // brings the mask region back to that depth; subtracting
                // again loses the enclosing artboard/mask scope and hides
                // all following siblings during cached replay.
                depth = max(value, 0); start = index + 1
            case .stencilEvenOddToggle(let value):
                execute(start..<index); encoder.setDepthStencilState(evenOddToggleStencilState)
                encoder.setStencilReferenceValue(UInt32(max(value, 0)))
                encoder.executeCommandsInBuffer(scene.indirectBuffer, range: index..<(index + 1))
                start = index + 1
            }
        }
        execute(start..<scene.states.count)
    }

    #if false
    private func makeGPUSceneResource() -> GPUSceneResource? {
        guard !capturedDraws.isEmpty else { return nil }
        let sourceTextures = capturedDraws.compactMap { draw -> MTLTexture? in
            guard case .texture(let textureDraw) = draw else { return nil }
            return textureDraw.texture
        }
        let atlas = makeTextureAtlas(for: sourceTextures)
        if !sourceTextures.isEmpty && atlas == nil {
            return nil
        }

        let drawCount = capturedDraws.count
        let descriptor = MTLIndirectCommandBufferDescriptor()
        descriptor.commandTypes = .draw
        descriptor.inheritPipelineState = false
        // Each compiled command owns its vertex/fragment buffers. Buffer
        // inheritance cannot be enabled when commands bind their own data.
        descriptor.inheritBuffers = false
        descriptor.maxVertexBufferBindCount = 2
        descriptor.maxFragmentBufferBindCount = 1
        guard let indirectBuffer = device.makeIndirectCommandBuffer(
            descriptor: descriptor,
            maxCommandCount: drawCount,
            options: .storageModeShared
        ) else {
            return nil
        }
        guard let cameraUniformBuffer = device.makeBuffer(
            length: MemoryLayout<Uniforms>.stride,
            options: .storageModeShared
        ) else {
            return nil
        }

        var vertexBuffers: [MTLBuffer] = []
        var textureBuffers: [MTLBuffer] = []
        var textureUniformBuffers: [MTLBuffer?] = Array(repeating: nil, count: drawCount)
        var argumentBuffers: [MTLBuffer?] = []
        var commandStates: [GPUSceneCommandState] = []
        vertexBuffers.reserveCapacity(drawCount)
        textureBuffers.reserveCapacity(drawCount)
        argumentBuffers.reserveCapacity(drawCount)
        for (index, captured) in capturedDraws.enumerated() {
            let command = indirectBuffer.indirectRenderCommandAt(index)
            command.setVertexBuffer(cameraUniformBuffer, offset: 0, at: 1)
            switch captured {
            case .color(let draw):
                let length = MemoryLayout<Vertex>.stride * draw.vertices.count
                guard let buffer = device.makeBuffer(bytes: draw.vertices, length: length, options: .storageModeShared) else {
                    return nil
                }
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(buffer, offset: 0, at: 0)
                command.drawPrimitives(draw.primitive, vertexStart: 0, vertexCount: draw.vertices.count, instanceCount: 1, baseInstance: 0)
                vertexBuffers.append(buffer)
                argumentBuffers.append(nil)
                commandStates.append(.content)
            case .texture(var draw):
                guard let atlas, let texture = draw.texture, let page = atlas.page(for: texture),
                      let region = page.region(for: texture) else { return nil }
                draw.vertices = draw.vertices.map { vertex in
                    var vertex = vertex
                    vertex.texCoord = SIMD2<Float>(
                        (Float(region.x) + vertex.texCoord.x * Float(region.width)) / Float(page.texture.width),
                        (Float(region.y) + vertex.texCoord.y * Float(region.height)) / Float(page.texture.height)
                    )
                    return vertex
                }
                let vertexLength = MemoryLayout<TextureVertex>.stride * draw.vertices.count
                guard let vertexBuffer = device.makeBuffer(bytes: draw.vertices, length: vertexLength, options: .storageModeShared),
                      let uniformBuffer = device.makeBuffer(bytes: [draw.uniforms], length: MemoryLayout<TextureUniforms>.stride, options: .storageModeShared) else {
                    return nil
                }
                guard let argumentBuffer = device.makeBuffer(
                    length: textureArgumentEncoder.encodedLength,
                    options: .storageModeShared
                ) else {
                    return nil
                }
                textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                textureArgumentEncoder.setTexture(page.texture, index: 0)
                textureArgumentEncoder.setSamplerState(samplerState, index: 1)
                textureArgumentEncoder.setSamplerState(patternSamplerState, index: 6)
                textureArgumentEncoder.setBuffer(uniformBuffer, offset: 0, index: 2)
                textureArgumentEncoder.setBuffer(nil, offset: 0, index: 3)
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(vertexBuffer, offset: 0, at: 0)
                command.setFragmentBuffer(argumentBuffer, offset: 0, at: 0)
                command.drawPrimitives(.triangleStrip, vertexStart: 0, vertexCount: draw.vertices.count, instanceCount: 1, baseInstance: 0)
                vertexBuffers.append(vertexBuffer)
                textureBuffers.append(uniformBuffer)
                textureUniformBuffers[index] = uniformBuffer
                argumentBuffers.append(argumentBuffer)
                commandStates.append(.staticTexture)
            case .dynamicTexture(let draw, let slot, let depth):
                let vertexLength = MemoryLayout<TextureVertex>.stride * draw.vertices.count
                guard let vertexBuffer = device.makeBuffer(bytes: draw.vertices, length: vertexLength, options: .storageModeShared),
                      let uniformBuffer = device.makeBuffer(bytes: [draw.uniforms], length: MemoryLayout<TextureUniforms>.stride, options: .storageModeShared) else {
                    return nil
                }
                let backdropFillBuffer = draw.backdropFills.isEmpty ? nil : device.makeBuffer(
                    bytes: draw.backdropFills,
                    length: MemoryLayout<BackdropFill>.stride * draw.backdropFills.count,
                    options: .storageModeShared
                )
                if !draw.backdropFills.isEmpty && backdropFillBuffer == nil {
                    return nil
                }
                guard let argumentBuffer = device.makeBuffer(
                    length: textureArgumentEncoder.encodedLength,
                    options: .storageModeShared
                ) else {
                    return nil
                }
                textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                textureArgumentEncoder.setSamplerState(samplerState, index: 1)
                textureArgumentEncoder.setSamplerState(patternSamplerState, index: 6)
                textureArgumentEncoder.setBuffer(uniformBuffer, offset: 0, index: 2)
                textureArgumentEncoder.setBuffer(backdropFillBuffer, offset: 0, index: 3)
                command.setRenderPipelineState(draw.pipeline)
                command.setVertexBuffer(vertexBuffer, offset: 0, at: 0)
                command.setFragmentBuffer(argumentBuffer, offset: 0, at: 0)
                command.drawPrimitives(.triangleStrip, vertexStart: 0, vertexCount: draw.vertices.count, instanceCount: 1, baseInstance: 0)
                vertexBuffers.append(vertexBuffer)
                textureBuffers.append(uniformBuffer)
                if let backdropFillBuffer {
                    textureBuffers.append(backdropFillBuffer)
                }
                textureUniformBuffers[index] = uniformBuffer
                argumentBuffers.append(argumentBuffer)
                commandStates.append(.dynamicTexture(slot: slot, depth: depth))
            case .stencil(let draw):
                let length = MemoryLayout<Vertex>.stride * draw.vertices.count
                guard let buffer = device.makeBuffer(bytes: draw.vertices, length: length, options: .storageModeShared) else {
                    return nil
                }
                command.setRenderPipelineState(stencilPipelineState)
                command.setVertexBuffer(buffer, offset: 0, at: 0)
                command.drawPrimitives(.triangle, vertexStart: 0, vertexCount: draw.vertices.count, instanceCount: 1, baseInstance: 0)
                vertexBuffers.append(buffer)
                argumentBuffers.append(nil)
                switch draw.mode {
                case .increment:
                    commandStates.append(.stencilIncrement(depth: draw.depth))
                case .decrement:
                    commandStates.append(.stencilDecrement(depth: draw.depth))
                }
            }
        }

        return GPUSceneResource(
            indirectBuffer: indirectBuffer,
            vertexBuffers: vertexBuffers,
            textureBuffers: textureBuffers,
            textureUniformBuffers: textureUniformBuffers,
            argumentBuffers: argumentBuffers,
            vertexResources: vertexBuffers + [cameraUniformBuffer],
            fragmentResources: textureBuffers
                + argumentBuffers.compactMap { $0 }
                + (atlas?.textures ?? []),
            cameraUniformBuffer: cameraUniformBuffer,
            commandStates: commandStates,
            commandCount: drawCount
        )
    }

    private func executeGPUScene(
        _ resource: inout GPUSceneResource,
        uniforms: Uniforms,
        dynamicTextures: [MTLTexture?],
        commandBuffer: MTLCommandBuffer,
        in encoder: MTLRenderCommandEncoder
    ) {
        resource.cameraUniformBuffer.contents()
            .bindMemory(to: Uniforms.self, capacity: 1)
            .pointee = uniforms
        encoder.useResource(resource.cameraUniformBuffer, usage: .read, stages: .vertex)
        if !resource.vertexResources.isEmpty {
            encoder.useResources(resource.vertexResources, usage: .read, stages: .vertex)
        }
        if !resource.fragmentResources.isEmpty {
            encoder.useResources(resource.fragmentResources, usage: .read, stages: .fragment)
        }
        var contentStencilDepth = 0
        func executeStaticRange(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            encoder.setDepthStencilState(contentStencilState)
            encoder.setStencilReferenceValue(UInt32(max(contentStencilDepth, 0)))
            encoder.executeCommandsInBuffer(resource.indirectBuffer, range: range)
        }

        var staticRangeStart = 0
        for index in 0..<resource.commandCount {
            switch resource.commandStates[index] {
            case .content, .staticTexture:
                continue
            case .stencilIncrement(let depth):
                executeStaticRange(staticRangeStart..<index)
                encoder.setDepthStencilState(maskIncrementStencilState)
                encoder.setStencilReferenceValue(UInt32(max(depth, 0)))
                encoder.executeCommandsInBuffer(resource.indirectBuffer, range: index..<(index + 1))
                contentStencilDepth = depth + 1
                staticRangeStart = index + 1
            case .stencilDecrement(let depth):
                executeStaticRange(staticRangeStart..<index)
                encoder.setDepthStencilState(maskDecrementStencilState)
                // Decrement must compare against the depth written by the
                // matching increment command, not the enclosing depth.
                encoder.setStencilReferenceValue(UInt32(max(depth + 1, 0)))
                encoder.executeCommandsInBuffer(resource.indirectBuffer, range: index..<(index + 1))
                // The serialized depth is the enclosing depth after the
                // matching mask closes. Do not decrement it a second time.
                contentStencilDepth = max(depth, 0)
                staticRangeStart = index + 1
            case .dynamicTexture(let slot, let depth):
                executeStaticRange(staticRangeStart..<index)
                if slot < dynamicTextures.count, let texture = dynamicTextures[slot] {
                    if index < resource.argumentBuffers.count,
                       let argumentBuffer = resource.argumentBuffers[index] {
                        textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
                        textureArgumentEncoder.setTexture(texture, index: 0)
                        encoder.useResource(argumentBuffer, usage: .read, stages: .fragment)
                        encoder.useResource(texture, usage: .read, stages: .fragment)
                    }
                    encoder.setDepthStencilState(contentStencilState)
                    encoder.setStencilReferenceValue(UInt32(max(depth, 0)))
                    encoder.executeCommandsInBuffer(resource.indirectBuffer, range: index..<(index + 1))
                }
                staticRangeStart = index + 1
            }
        }
        executeStaticRange(staticRangeStart..<resource.commandCount)
    }

    private struct TextureAtlasRegion {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
    }

    private struct TextureAtlasPage {
        var texture: MTLTexture
        var regions: [ObjectIdentifier: TextureAtlasRegion]

        func region(for texture: MTLTexture) -> TextureAtlasRegion? {
            regions[ObjectIdentifier(texture)]
        }
    }

    private struct TextureAtlas {
        var pages: [MTLPixelFormat: TextureAtlasPage]
        var textures: [MTLTexture] { pages.values.map(\.texture) }

        func page(for texture: MTLTexture) -> TextureAtlasPage? {
            pages[texture.pixelFormat]
        }
    }

    private func makeTextureAtlas(for textures: [MTLTexture]) -> TextureAtlas? {
        var unique: [ObjectIdentifier: MTLTexture] = [:]
        for texture in textures {
            guard texture.pixelFormat == .bgra8Unorm_srgb
                || texture.pixelFormat == .bgra8Unorm
                || texture.pixelFormat == .rgba8Unorm
                || texture.pixelFormat == .rgba8Unorm_srgb
                || texture.pixelFormat == .rgba16Unorm else {
                return nil
            }
            unique[ObjectIdentifier(texture)] = texture
        }
        guard !unique.isEmpty else { return nil }

        let grouped = Dictionary(grouping: unique.values) { $0.pixelFormat }
        var pages: [MTLPixelFormat: TextureAtlasPage] = [:]
        for (pixelFormat, group) in grouped {
            let maxWidth = 16_384
            var regions: [ObjectIdentifier: TextureAtlasRegion] = [:]
            var cursorX = 0
            var cursorY = 0
            var rowHeight = 0
            var atlasWidth = 1
            var atlasHeight = 1
            for texture in group {
                let width = texture.width
                let height = texture.height
                guard width > 0, height > 0,
                      width <= maxWidth, height <= 16_384 else {
                    return nil
                }
                if cursorX + width > maxWidth {
                    cursorX = 0
                    cursorY += rowHeight
                    rowHeight = 0
                }
                guard cursorY + height <= 16_384 else { return nil }
                regions[ObjectIdentifier(texture)] = TextureAtlasRegion(
                    x: cursorX, y: cursorY, width: width, height: height
                )
                cursorX += width
                rowHeight = max(rowHeight, height)
                atlasWidth = max(atlasWidth, cursorX)
                atlasHeight = max(atlasHeight, cursorY + rowHeight)
            }

            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixelFormat,
                width: atlasWidth,
                height: atlasHeight,
                mipmapped: false
            )
            descriptor.storageMode = .private
            descriptor.usage = [.shaderRead]
            guard let atlasTexture = device.makeTexture(descriptor: descriptor),
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let blit = commandBuffer.makeBlitCommandEncoder() else {
                return nil
            }
            for texture in group {
                guard let region = regions[ObjectIdentifier(texture)] else { continue }
                blit.copy(
                    from: texture,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: region.width, height: region.height, depth: 1),
                    to: atlasTexture,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: region.x, y: region.y, z: 0)
                )
            }
            blit.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            guard commandBuffer.status == .completed else { return nil }
            pages[pixelFormat] = TextureAtlasPage(texture: atlasTexture, regions: regions)
        }
        return TextureAtlas(pages: pages)
    }

    #endif

    private func compileRenderPackets(in nodes: [RenderNode]) {
        var packets: [RenderPacket] = []
        var canUseFlatPath = true
        var hasEnabledEffects = false
        var worldTransforms: [NodeID: WorldTransform] = [:]
        var maskNodeCount = 0
        var clipNodeCount = 0

        func visit(
            _ node: RenderNode,
            ancestry: [RenderNode],
            parentWorldTransform: WorldTransform
        ) {
            let worldTransform = parentWorldTransform.concatenating(.local(for: node))
            worldTransforms[node.id] = worldTransform
            let shallowNode = RenderNode(
                id: node.id,
                name: node.name,
                bounds: node.bounds,
                transform: node.transform,
                booleanOperation: node.booleanOperation,
                visibility: node.visibility,
                locked: node.locked,
                opacity: node.opacity,
                blendMode: node.blendMode,
                fills: node.fills,
                strokes: node.strokes,
                effects: node.effects,
                nodePayload: node.nodePayload,
                isMask: node.isMask,
                children: []
            )
            let shallowAncestry = ancestry.map { ancestor in
                RenderNode(
                    id: ancestor.id,
                    name: ancestor.name,
                    bounds: ancestor.bounds,
                    transform: ancestor.transform,
                    booleanOperation: ancestor.booleanOperation,
                    visibility: ancestor.visibility,
                    locked: ancestor.locked,
                    opacity: ancestor.opacity,
                    blendMode: ancestor.blendMode,
                    fills: ancestor.fills,
                    strokes: ancestor.strokes,
                    effects: ancestor.effects,
                    nodePayload: ancestor.nodePayload,
                    isMask: ancestor.isMask,
                    children: []
                )
            }
            packets.append(
                RenderPacket(
                    node: shallowNode,
                    ancestry: shallowAncestry,
                    worldBounds: transformedBounds(node.bounds, through: ancestry + [shallowNode]),
                    isLeaf: node.children.isEmpty
                )
            )

            if node.isMask {
                maskNodeCount += 1
            }
            if node.effects.contains(where: { effect in
                effect.enabled && (effect.kind.isLayerImageEffect || effect.kind.isBackdropEffect)
            }) {
                hasEnabledEffects = true
            }
            if shouldClipChildren(of: node) {
                clipNodeCount += 1
            }
            // ShapeGroups are hierarchy-dependent paint operations. A flat
            // packet pass cannot know whether a group's own compound mesh is
            // valid because its packets intentionally store shallow ancestry.
            // Keep the tree path for all ShapeGroups so an empty parent still
            // recurses into its serialized children, while a valid compound
            // parent can stop recursion in drawNodeTree.
            let isShapeGroup: Bool = {
                guard case .group(let group) = node.nodePayload else { return false }
                return group.isSketchShapeGroup
            }()
            if node.isMask || shouldClipChildren(of: node) || isShapeGroup {
                canUseFlatPath = false
            }

            let nextAncestry = ancestry + [shallowNode]
            for child in node.children {
                visit(
                    child,
                    ancestry: nextAncestry,
                    parentWorldTransform: worldTransform
                )
            }
        }

        for node in nodes {
            visit(
                node,
                ancestry: [],
                parentWorldTransform: WorldTransform()
            )
        }

        renderPackets = packets
        renderPacketIndex = Dictionary(uniqueKeysWithValues: packets.map { ($0.node.id, $0) })
        renderPacketsCanUseFlatPath = canUseFlatPath
        renderPacketsHaveNonCacheableEffects = hasEnabledEffects
        compiledWorldTransforms = worldTransforms
        compiledMaskNodes = maskNodeCount
        compiledClipNodes = clipNodeCount
    }

    private var canvasDepthStencilTexture: MTLTexture?

    #if false
    private func renderBackdropSourceTexture(
        in commandBuffer: MTLCommandBuffer,
        resource: inout GPUSceneResource,
        dynamicTextures: [MTLTexture?],
        viewport: CanvasViewport,
        size: SIMD2<Float>,
        displayScale: SIMD2<Float>
    ) -> BackdropSource? {
        guard let sourceBounds = compiledBackdropSourceBounds else { return nil }
        let sourceViewport = CanvasViewport(
            origin: sourceBounds.origin,
            zoomScale: viewport.zoomScale,
            viewportSize: sourceBounds.size
        )
        let width = max(Int(ceil(sourceBounds.size.width * viewport.zoomScale * Double(displayScale.x))), 1)
        let height = max(Int(ceil(sourceBounds.size.height * viewport.zoomScale * Double(displayScale.y))), 1)
        let sourceSize = SIMD2<Float>(Float(width), Float(height))
        guard let colorTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .bgra8Unorm),
              let depthTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .depth32Float_stencil8) else { return nil }

        let descriptor = makeOffscreenRenderPassDescriptor(colorTexture: colorTexture, depthStencilTexture: depthTexture)
        guard let descriptor,
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return nil }
        var uniforms = Uniforms(
            viewportSize: sourceSize,
            cameraOrigin: SIMD2<Float>(Float(sourceViewport.origin.x), Float(sourceViewport.origin.y)),
            cameraScale: SIMD2<Float>(
                Float(sourceViewport.zoomScale) * displayScale.x,
                Float(sourceViewport.zoomScale) * displayScale.y
            )
        )
        encoder.setRenderPipelineState(colorPipelineState)
        activePipelineState = colorPipelineState
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        drawBackground(in: encoder, viewport: sourceViewport, size: sourceSize)
        drawGrid(in: encoder, viewport: sourceViewport, size: sourceSize, displayScale: displayScale)
        executeGPUScene(
            &resource,
            uniforms: uniforms,
            dynamicTextures: dynamicTextures,
            commandBuffer: commandBuffer,
            in: encoder
        )
        encoder.endEncoding()
        return BackdropSource(texture: colorTexture, viewport: sourceViewport)
    }

    #endif

    private func makeCanvasDepthStencilTexture(size: CGSize) -> MTLTexture? {
        let maxTextureDimension = 16_384
        let width = min(max(Int(size.width.rounded(.up)), 1), maxTextureDimension)
        let height = min(max(Int(size.height.rounded(.up)), 1), maxTextureDimension)
        if let texture = canvasDepthStencilTexture,
           texture.width == width,
           texture.height == height {
            return texture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float_stencil8,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget]
        let texture = device.makeTexture(descriptor: descriptor)
        canvasDepthStencilTexture = texture
        return texture
    }

    private func drawBackground(in encoder: MTLRenderCommandEncoder, viewport: CanvasViewport, size: SIMD2<Float>) {
        encoder.setRenderPipelineState(colorPipelineState)
        activePipelineState = colorPipelineState
        encoder.setVertexBuffer(canvasQuadBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func drawGrid(
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        size: SIMD2<Float>,
        displayScale: SIMD2<Float>
    ) {
        encoder.setRenderPipelineState(gridPipelineState)
        activePipelineState = gridPipelineState
        encoder.setVertexBuffer(canvasQuadBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func drawRenderScene(
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        size: SIMD2<Float>,
        displayScale: SIMD2<Float>,
        renderScene: RenderScene?,
        overlay: CanvasMetalInteractionOverlay,
        excludedNodeIDs: Set<NodeID> = [],
        backdropSource: BackdropSource? = nil,
        allowCulling: Bool = false,
        completeRender: Bool = false
    ) {
        guard let renderScene else { return }

        if renderPacketsCanUseFlatPath,
           (overlay == .empty || overlay.hasGeometryPreview),
           backdropSource == nil,
           !allowCulling {
            activeCompiledWorldTransforms = overlay.hasGeometryPreview ? nil : compiledWorldTransforms
            defer { activeCompiledWorldTransforms = nil }
            // The flat path has no masks or nested clip scopes. Set the
            // common depth state once and let adjacent nodes share batches.
            encoder.setDepthStencilState(contentStencilState)
            encoder.setStencilReferenceValue(0)
            for packet in renderPackets {
                let displayNode = previewNode(for: packet.node, ancestry: packet.ancestry, overlay: overlay)
                let previewAncestry = previewNodesForAncestry(packet.ancestry, overlay: overlay)
                if excludedNodeIDs.contains(packet.node.id)
                    || previewAncestry.contains(where: { excludedNodeIDs.contains($0.id) })
                    || previewAncestry.contains(where: { ancestor in
                        if case .group(let group) = ancestor.nodePayload {
                            return group.isSketchShapeGroup
                        }
                        return false
                    }) {
                    continue
                }
                drawNodeTree(
                    displayNode,
                    ancestry: previewAncestry,
                    clipDepth: 0,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: displayScale,
                    overlay: overlay,
                    completeRender: completeRender
                )
            }
            drawCanvasNodeLabels(
                for: renderScene.rootNodes,
                in: encoder,
                viewport: viewport,
                pixelScale: displayScale
            )
            return
        }

        drawNodeSequence(
            renderScene.rootNodes,
            ancestry: [],
            clipDepth: 0,
            in: encoder,
            viewport: viewport,
            pixelScale: displayScale,
            overlay: overlay,
            excludedNodeIDs: excludedNodeIDs,
            backdropSource: backdropSource,
            allowCulling: allowCulling,
            completeRender: completeRender
        )
        drawCanvasNodeLabels(
            for: renderScene.rootNodes,
            in: encoder,
            viewport: viewport,
            pixelScale: displayScale
        )
    }

    private func drawCanvasNodeLabels(
        for nodes: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        labelsRootContainers: Bool = true
    ) {
        // Labels are editor chrome, outside every document Artboard. A
        // preceding clipped Artboard leaves the encoder in its stencil
        // decrement state; restore the root content state before emitting
        // text so the title is not rejected by that Artboard's mask.
        flushGeometryBatch(in: encoder)
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(0)
        drawCanvasNodeLabelsRecursively(
            for: nodes,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale,
            labelsRootContainers: labelsRootContainers
        )
    }

    private func drawCanvasNodeLabelsRecursively(
        for nodes: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        labelsRootContainers: Bool
    ) {
        for node in nodes where node.visibility {
            // Sketch displays a canvas title for every layer directly under
            // a page, including a lone shape or bitmap rather than only
            // artboards. Nested document layers do not get canvas chrome.
            guard labelsRootContainers else {
                drawCanvasNodeLabelsRecursively(
                    for: node.children,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale,
                    labelsRootContainers: false
                )
                continue
            }
            let title = node.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                drawCanvasNodeLabelsRecursively(
                    for: node.children,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale,
                    labelsRootContainers: false
                )
                continue
            }

            // Artboard labels are canvas chrome, not document nodes. They use
            // the same CoreText-to-Metal texture path as imported text, while
            // remaining outside the document layer tree and selection model.
            // Keep the title readable as the camera zooms out. The title is
            // still positioned in document space, so its document-space font
            // size has to grow inversely with zoom in order to preserve a
            // minimum screen-space size. This intentionally applies only to
            // editor chrome; document text must retain its serialized size.
            let minimumTitlePointSize = 12.0
            let titleFontSize = max(14.0, minimumTitlePointSize / max(viewport.zoomScale, 0.0001))
            let titleGap = 4.0 / max(viewport.zoomScale, 0.0001)
            let labelHeight = max(20.0, titleFontSize * 1.5)
            let labelWidth = max(node.bounds.size.width, 1)
            let displayTitle = middleTruncatedCanvasTitle(
                title,
                maxWidth: labelWidth,
                fontSize: titleFontSize
            )
            let labelBounds = Rect2D(
                origin: Point2D(
                    x: node.bounds.minX,
                    y: node.bounds.minY - titleGap - labelHeight
                ),
                size: Size2D(width: labelWidth, height: labelHeight)
            )
            let text = TextData(
                horizontalAlignment: .left,
                verticalAlignment: .middle,
                isFixedWidth: true,
                content: displayTitle,
                fontName: "SF Pro",
                fontSize: titleFontSize
            )
            let labelNode = RenderNode(
                id: node.id,
                name: title,
                bounds: labelBounds,
                transform: .init(),
                visibility: true,
                locked: true,
                opacity: 1,
                fills: [FillStyle(color: .hex("#555555"))],
                strokes: [],
                effects: [],
                nodePayload: .text(text)
            )
            drawTextNode(
                labelNode,
                text: text,
                blendMode: "normal",
                nodeOpacity: 1,
                transformChain: [],
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            drawCanvasNodeLabelsRecursively(
                for: node.children,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale,
                labelsRootContainers: false
            )
        }
    }

    private func middleTruncatedCanvasTitle(
        _ title: String,
        maxWidth: Double,
        fontSize: Double
    ) -> String {
        let font = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        func width(_ value: String) -> Double {
            value.size(withAttributes: attributes).width
        }
        guard width(title) > maxWidth else { return title }

        let characters = Array(title)
        let ellipsis = "..."
        guard width(ellipsis) <= maxWidth else { return "…" }
        for visibleCount in stride(from: characters.count - 1, through: 1, by: -1) {
            let prefixCount = max(1, Int(Double(visibleCount) * 0.4))
            let suffixCount = max(0, visibleCount - prefixCount)
            let candidate = String(characters.prefix(prefixCount))
                + ellipsis
                + String(characters.suffix(suffixCount))
            if width(candidate) <= maxWidth {
                return candidate
            }
        }
        return ellipsis
    }

    private func drawInteractionOverlay(
        _ overlay: CanvasMetalInteractionOverlay,
        renderScene: RenderScene?,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        size: SIMD2<Float>,
        displayScale: SIMD2<Float>
    ) {
        guard renderScene != nil else { return }
        let pixelScale = displayScale

        if let marqueeRect = overlay.marqueeRect, !marqueeRect.isEmpty {
            drawMarquee(
                marqueeRect,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }

        if !overlay.selectedNodeIDs.isEmpty {
            let selectedNodes = overlay.selectedNodeIDs.compactMap { nodeID -> SelectedRenderNode? in
                guard let packet = renderPacketIndex[nodeID] else { return nil }
                return SelectedRenderNode(node: packet.node, ancestry: packet.ancestry)
            }

            for selected in selectedNodes where selected.node.visibility {
                // The frame must be built from the same preview nodes as the
                // live scene.  Mixing pending bounds with the old ancestry
                // leaves rotation/scale centers at the pre-drag position.
                let node = previewNode(for: selected.node, ancestry: selected.ancestry, overlay: overlay)
                let previewAncestry = previewNodesForAncestry(selected.ancestry, overlay: overlay)
                let isGroupSelection: Bool = {
                    if case .group = node.nodePayload { return !node.children.isEmpty }
                    return false
                }()
                let bounds = isGroupSelection
                    ? previewWorldSubtreeBounds(for: node, ancestry: previewAncestry, overlay: overlay)
                    : selectionBounds(for: node, overlay: overlay)
                let color = node.id == overlay.primaryNodeID
                    ? SIMD4<Float>(0.0, 0.48, 1.0, 1)
                    : SIMD4<Float>(0.0, 0.48, 1.0, 0.6)
                // Group bounds above are already in canvas/world coordinates.
                // Applying the group's transform again would distort both
                // the size and position of the selection frame. Leaf nodes
                // retain the existing local-bounds + transform path.
                let transformChain = isGroupSelection ? [] : previewAncestry + [node]
                let editingPath = overlay.editingNodeID == node.id
                    ? (overlay.pendingPathByNodeID[node.id] ?? overlay.editingPath)
                    : nil
                if let path = editingPath {
                    // Vector editing uses the actual contour, not the layer's
                    // rectangular bounds. Drawing the bounds here makes a
                    // path editor look identical to the resize overlay.
                    var outlineNode = node
                    outlineNode.nodePayload = .path(path)
                    let outlineMesh = geometryCache.mesh(for: outlineNode)
                    let outlineStyle = StrokeStyle(
                        enabled: true,
                        color: .rgba(0, 0.48, 1, 1),
                        opacity: 1,
                        width: 1,
                        position: .center,
                        lineCap: .round,
                        lineJoin: .round
                    )
                    drawStroke(
                        outlineStyle,
                        nodeOpacity: 1,
                        mesh: outlineMesh,
                        blendMode: "normal",
                        transformChain: transformChain,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                    drawVectorEditingPoints(
                        path,
                        transformChain: transformChain,
                        selectedPointIDs: overlay.selectedPathPointIDs,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                } else {
                    drawStrokedRect(bounds, blendMode: "normal", transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
                }
                if case .path = node.nodePayload,
                   let parent = selected.ancestry.last,
                   case .group(let group) = parent.nodePayload,
                   group.isSketchShapeGroup {
                    let mesh = geometryCache.mesh(for: node)
                    let outline = StrokeStyle(
                        enabled: true,
                        color: .rgba(0, 0.48, 1, 1),
                        opacity: 1,
                        width: 1,
                        position: .center,
                        lineCap: .round,
                        lineJoin: .round
                    )
                    drawStroke(
                        outline,
                        nodeOpacity: 1,
                        mesh: mesh,
                        blendMode: "normal",
                        transformChain: transformChain,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
                if !node.locked, overlay.editingNodeID != node.id {
                    drawSelectionHandles(
                        for: bounds,
                        transformChain: transformChain,
                        color: color,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
            }
        }

        // Sketch shows a lightweight boundary for the layer under the pointer;
        // it is separate from selection and never gets selection handles.
        if let hoveredNodeID = overlay.hoveredNodeID,
           !overlay.selectedNodeIDs.contains(hoveredNodeID) {
            let hoveredNodes: [SelectedRenderNode] = renderPacketIndex[hoveredNodeID].map { packet in
                [SelectedRenderNode(node: packet.node, ancestry: packet.ancestry)]
            } ?? []
            for hovered in hoveredNodes where hovered.node.visibility {
                let transformChain = hovered.ancestry + [hovered.node]
                drawStrokedRect(
                    hovered.node.bounds,
                    blendMode: "normal",
                    transformChain: transformChain,
                    color: SIMD4<Float>(0.31, 0.27, 1.0, 0.72),
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        }

        if let editor = overlay.radialGradientEditor {
            drawRadialGradientEditor(editor, in: encoder, viewport: viewport, pixelScale: pixelScale)
        }

        // Guides belong to an active drag/resize preview. Do not present a
        // stale guide payload as purple borders around imported icon/text
        // layers after the interaction has already settled.
        let hasPendingInteraction = !overlay.pendingBoundsByNodeID.isEmpty
            || !overlay.pendingPathByNodeID.isEmpty
            || overlay.marqueeRect != nil
        if !overlay.activeAlignmentGuides.isEmpty, hasPendingInteraction {
            drawAlignmentGuides(
                overlay.activeAlignmentGuides,
                in: encoder,
                viewport: viewport,
                displayScale: displayScale
            )
        }
        if let stackDropGuide = overlay.stackDropGuide, hasPendingInteraction {
            drawStackDropGuide(stackDropGuide, in: encoder, viewport: viewport, displayScale: displayScale)
        }
    }

    private func drawMarquee(
        _ rect: Rect2D,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let normalized = rect.normalized
        let topLeft = screenPoint(
            from: Point2D(x: normalized.minX, y: normalized.minY),
            viewport: viewport,
            pixelScale: pixelScale
        )
        let topRight = screenPoint(
            from: Point2D(x: normalized.maxX, y: normalized.minY),
            viewport: viewport,
            pixelScale: pixelScale
        )
        let bottomRight = screenPoint(
            from: Point2D(x: normalized.maxX, y: normalized.maxY),
            viewport: viewport,
            pixelScale: pixelScale
        )
        let bottomLeft = screenPoint(
            from: Point2D(x: normalized.minX, y: normalized.maxY),
            viewport: viewport,
            pixelScale: pixelScale
        )
        let fillColor = SIMD4<Float>(0.0, 0.48, 1.0, 0.12)
        let strokeColor = SIMD4<Float>(0.0, 0.48, 1.0, 0.95)
        drawVertices(
            [
                Vertex(position: topLeft, color: fillColor),
                Vertex(position: topRight, color: fillColor),
                Vertex(position: bottomLeft, color: fillColor),
                Vertex(position: bottomLeft, color: fillColor),
                Vertex(position: topRight, color: fillColor),
                Vertex(position: bottomRight, color: fillColor)
            ],
            primitive: .triangle,
            in: encoder,
            blendMode: "normal"
        )
        drawVertices(
            [
                Vertex(position: topLeft, color: strokeColor),
                Vertex(position: topRight, color: strokeColor),
                Vertex(position: topRight, color: strokeColor),
                Vertex(position: bottomRight, color: strokeColor),
                Vertex(position: bottomRight, color: strokeColor),
                Vertex(position: bottomLeft, color: strokeColor),
                Vertex(position: bottomLeft, color: strokeColor),
                Vertex(position: topLeft, color: strokeColor)
            ],
            primitive: .line,
            in: encoder
        )
    }

    private func collectNodes(
        in nodes: [RenderNode],
        ancestry: [RenderNode] = [],
        matching nodeIDs: Set<NodeID>,
        into result: inout [SelectedRenderNode]
    ) {
        for node in nodes {
            if nodeIDs.contains(node.id) {
                result.append(SelectedRenderNode(node: node, ancestry: ancestry))
            }
            collectNodes(in: node.children, ancestry: ancestry + [node], matching: nodeIDs, into: &result)
        }
    }

    private func previewNodesForAncestry(
        _ ancestry: [RenderNode],
        overlay: CanvasMetalInteractionOverlay
    ) -> [RenderNode] {
        ancestry.enumerated().map { index, ancestor in
            previewNode(
                for: ancestor,
                ancestry: Array(ancestry.prefix(index)),
                overlay: overlay
            )
        }
    }

    private func previewNode(
        for node: RenderNode,
        ancestry: [RenderNode] = [],
        overlay: CanvasMetalInteractionOverlay
    ) -> RenderNode {
        // Path-point drags update the path's bounds even when there is no
        // separate pending bounds entry.  Keeping the old bounds here makes
        // the transform center and the preview geometry disagree.
        let directBounds = overlay.pendingBoundsByNodeID[node.id]
            ?? overlay.pendingPathByNodeID[node.id]?.bounds
        var inheritedDelta = Point2D(x: 0, y: 0)
        for ancestor in ancestry.reversed() {
            let pending = overlay.pendingBoundsByNodeID[ancestor.id]
                ?? overlay.pendingPathByNodeID[ancestor.id]?.bounds
            guard let pending else { continue }
            inheritedDelta = Point2D(
                x: pending.origin.x - ancestor.bounds.origin.x,
                y: pending.origin.y - ancestor.bounds.origin.y
            )
            break
        }
        let bounds = directBounds ?? Rect2D(
            origin: Point2D(
                x: node.bounds.origin.x + inheritedDelta.x,
                y: node.bounds.origin.y + inheritedDelta.y
            ),
            size: node.bounds.size
        )
        var fills = node.fills
        if let radialOverride = overlay.radialGradientOverride,
           radialOverride.nodeID == node.id,
           fills.indices.contains(radialOverride.fillIndex) {
            fills[radialOverride.fillIndex].gradient = radialOverride.gradient
        }
        // Path geometry is stored in document coordinates, unlike a
        // rectangle whose geometry is regenerated from `bounds`.  Updating
        // only the preview bounds therefore moves the selection frame while
        // the path/icon itself remains at its old position.  This is most
        // visible when dragging a group: the inherited delta reaches the
        // child bounds, but not the child's path points.
        let directDelta = directBounds.map {
            Point2D(
                x: $0.origin.x - node.bounds.origin.x,
                y: $0.origin.y - node.bounds.origin.y
            )
        } ?? Point2D(x: 0, y: 0)
        let geometryDelta = Point2D(
            x: directDelta.x + inheritedDelta.x,
            y: directDelta.y + inheritedDelta.y
        )
        let payload: NodePayload
        if case .path(let originalPath) = node.nodePayload {
            let path = overlay.pendingPathByNodeID[node.id] ?? originalPath
            payload = .path(
                translatedPathData(
                    path,
                    by: overlay.pendingPathByNodeID[node.id] == nil
                        ? geometryDelta
                        : inheritedDelta
                )
            )
        } else {
            payload = node.nodePayload
        }
        // A Boolean ShapeGroup paints from its compound mesh and therefore
        // does not recurse into its children once that mesh is available.
        // During a live resize the overlay updates the child bounds/paths,
        // but leaving `children` untouched here makes the group mesh use the
        // old contours while only the selection frame moves. Build preview
        // children at this boundary so the compound geometry is regenerated
        // from the same pending data as the handles.
        let previewChildren = node.children.map { child in
            previewNode(
                for: child,
                ancestry: ancestry + [node],
                overlay: overlay
            )
        }
        guard bounds != node.bounds
                || payload != node.nodePayload
                || fills != node.fills
                || previewChildren != node.children else { return node }
        return RenderNode(
            id: node.id,
            name: node.name,
            bounds: bounds,
            transform: node.transform,
            visibility: node.visibility,
            locked: node.locked,
            opacity: node.opacity,
            blendMode: node.blendMode,
            fills: fills,
            strokes: node.strokes,
            effects: node.effects,
            nodePayload: payload,
            isMask: node.isMask,
            children: previewChildren
        )
    }

    private func translatedPathData(_ path: PathData, by delta: Point2D) -> PathData {
        guard delta.x != 0 || delta.y != 0 else { return path }
        var translated = path
        translated.contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                PathPoint(
                    id: point.id,
                    position: Point2D(
                        x: point.position.x + delta.x,
                        y: point.position.y + delta.y
                    ),
                    inHandle: point.inHandle.map {
                        Point2D(x: $0.x + delta.x, y: $0.y + delta.y)
                    },
                    outHandle: point.outHandle.map {
                        Point2D(x: $0.x + delta.x, y: $0.y + delta.y)
                    },
                    cornerRadius: point.cornerRadius,
                    cornerStyle: point.cornerStyle,
                    curveMode: point.curveMode,
                    pointRadiusBehaviour: point.pointRadiusBehaviour
                )
            })
        }
        return translated
    }

    private func selectionBounds(for node: RenderNode, overlay: CanvasMetalInteractionOverlay) -> Rect2D {
        let ownBounds = overlay.pendingBoundsByNodeID[node.id]
            ?? overlay.pendingPathByNodeID[node.id]?.bounds
            ?? node.bounds
        guard case .group = node.nodePayload, node.children.isEmpty == false else {
            return ownBounds
        }

        // A Sketch ShapeGroup's serialized frame can remain unchanged while
        // an operand moves outside that frame. The selection box must follow
        // the rendered compound shape, including live preview bounds.
        return node.children.reduce(ownBounds) { result, child in
            result.union(previewSubtreeBounds(for: child, ancestry: [], overlay: overlay))
        }
    }

    private func previewWorldSubtreeBounds(
        for node: RenderNode,
        ancestry: [RenderNode],
        overlay: CanvasMetalInteractionOverlay
    ) -> Rect2D {
        let ownBounds = overlay.pendingBoundsByNodeID[node.id]
            ?? overlay.pendingPathByNodeID[node.id]?.bounds
            ?? node.bounds
        let worldBounds = transformedBounds(ownBounds, through: ancestry + [node])
        let isContainer = node.children.isEmpty == false
        var result: Rect2D? = isContainer ? nil : worldBounds
        for child in node.children {
            let childBounds = previewWorldSubtreeBounds(
                for: child,
                ancestry: ancestry + [node],
                overlay: overlay
            )
            result = result.map { $0.union(childBounds) } ?? childBounds
        }
        // Empty containers still need a selectable frame; populated groups
        // use only their rendered descendants so a stale parent frame cannot
        // enlarge the selection box.
        return result ?? worldBounds
    }

    private func previewSubtreeBounds(
        for node: RenderNode,
        ancestry: [RenderNode],
        overlay: CanvasMetalInteractionOverlay
    ) -> Rect2D {
        let ownBounds = overlay.pendingBoundsByNodeID[node.id]
            ?? overlay.pendingPathByNodeID[node.id]?.bounds
            ?? node.bounds
        let transformedOwnBounds = transformedBounds(ownBounds, through: ancestry + [node])
        return node.children.reduce(transformedOwnBounds) { result, child in
            result.union(previewSubtreeBounds(for: child, ancestry: ancestry + [node], overlay: overlay))
        }
    }

    private func drawAlignmentGuides(
        _ guides: [AlignmentGuide],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        displayScale: SIMD2<Float>
    ) {
        let guideColor = SIMD4<Float>(0.84, 0.22, 0.63, 1)
        let guideWidth: Float = 2
        for guide in guides {
            let start = screenPoint(from: guide.start, viewport: viewport, pixelScale: displayScale)
            let end = screenPoint(from: guide.end, viewport: viewport, pixelScale: displayScale)
            let vertices = guide.kind == AlignmentGuide.Kind.snap
                ? dashedLineVertices(from: start, to: end, color: guideColor, width: guideWidth)
                : thickLineVertices(from: start, to: end, color: guideColor, width: guideWidth)
            drawVertices(vertices, primitive: .triangle, in: encoder)
        }
    }

    private func drawStackDropGuide(
        _ guide: StackDropGuide,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        displayScale: SIMD2<Float>
    ) {
        let color = SIMD4<Float>(0.10, 0.48, 0.96, 1)
        let start = screenPoint(from: guide.start, viewport: viewport, pixelScale: displayScale)
        let end = screenPoint(from: guide.end, viewport: viewport, pixelScale: displayScale)
        drawVertices(
            thickLineVertices(from: start, to: end, color: color, width: 3),
            primitive: .triangle,
            in: encoder
        )
    }

    private func dashedLineVertices(
        from start: SIMD2<Float>,
        to end: SIMD2<Float>,
        color: SIMD4<Float>,
        width: Float
    ) -> [Vertex] {
        let delta = end - start
        let length = simd_length(delta)
        guard length > 0 else {
            return thickLineVertices(from: start, to: end, color: color, width: width)
        }

        let dashLength: Float = 6
        let gapLength: Float = 4
        let unit = delta / length
        var position: Float = 0
            var vertices: [Vertex] = []

        while position < length {
            let segmentEnd = min(position + dashLength, length)
            let segmentStartPoint = start + unit * position
            let segmentEndPoint = start + unit * segmentEnd
            vertices.append(contentsOf: thickLineVertices(
                from: segmentStartPoint,
                to: segmentEndPoint,
                color: color,
                width: width
            ))
            position += dashLength + gapLength
        }

        return vertices
    }

    private func thickLineVertices(
        from start: SIMD2<Float>,
        to end: SIMD2<Float>,
        color: SIMD4<Float>,
        width: Float
    ) -> [Vertex] {
        let delta = end - start
        let length = simd_length(delta)
        guard length > 0 else {
            return []
        }
        let normal = SIMD2<Float>(-delta.y, delta.x) / length * (width * 0.5)
        let a = start + normal
        let b = start - normal
        let c = end + normal
        let d = end - normal
        return [
            Vertex(position: a, color: color),
            Vertex(position: b, color: color),
            Vertex(position: c, color: color),
            Vertex(position: c, color: color),
            Vertex(position: b, color: color),
            Vertex(position: d, color: color)
        ]
    }

    private func screenPoint(
        from point: Point2D,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> SIMD2<Float> {
        let viewPoint = viewport.viewPoint(from: point)
        return SIMD2<Float>(
            Float(viewPoint.x) * pixelScale.x,
            Float(viewPoint.y) * pixelScale.y
        )
    }

    private func drawSelectionHandles(
        for bounds: Rect2D,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let rect = bounds.normalized
        let anchors = [
            Point2D(x: rect.minX, y: rect.minY),
            Point2D(x: rect.minX + rect.size.width * 0.5, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.minY),
            Point2D(x: rect.minX, y: rect.minY + rect.size.height * 0.5),
            Point2D(x: rect.maxX, y: rect.minY + rect.size.height * 0.5),
            Point2D(x: rect.minX, y: rect.maxY),
            Point2D(x: rect.minX + rect.size.width * 0.5, y: rect.maxY),
            Point2D(x: rect.maxX, y: rect.maxY)
        ]
        let handleSize = max(6, 7 * max(pixelScale.x, pixelScale.y))
        for point in anchors {
            drawScreenRect(
                centeredAt: pixelPoint(from: point, transformChain: transformChain, viewport: viewport, pixelScale: pixelScale),
                side: handleSize,
                color: color,
                in: encoder
            )
        }
    }

    private func drawVectorEditingPoints(
        _ path: PathData,
        transformChain: [RenderNode],
        selectedPointIDs: Set<UUID>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let scale = max(pixelScale.x, pixelScale.y)
        for point in path.points {
            let center = pixelPoint(
                from: point.position,
                transformChain: transformChain,
                viewport: viewport,
                pixelScale: pixelScale
            )
            let selected = selectedPointIDs.contains(point.id)
            drawScreenFilledCircle(
                centeredAt: center,
                radius: (selected ? 5.5 : 4.5) * scale,
                color: SIMD4<Float>(0.0, 0.48, 1.0, 1),
                in: encoder
            )
            drawScreenFilledCircle(
                centeredAt: center,
                radius: (selected ? 3.0 : 2.5) * scale,
                color: SIMD4<Float>(1, 1, 1, 1),
                in: encoder
            )
        }
    }

    private func drawRadialGradientEditor(
        _ editor: CanvasRadialGradientEditor,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let center = screenPoint(from: editor.center, viewport: viewport, pixelScale: pixelScale)
        let axisEnd = screenPoint(from: editor.axisEnd, viewport: viewport, pixelScale: pixelScale)
        let ratioPoint = screenPoint(from: editor.ratioPoint, viewport: viewport, pixelScale: pixelScale)
        let guideColor = SIMD4<Float>(0.18, 0.18, 0.18, 0.88)
        let lineWidth = max(2.0, 1.5 * max(pixelScale.x, pixelScale.y))
        drawScreenSegment(from: center, to: axisEnd, width: lineWidth, color: guideColor, in: encoder)
        drawScreenSegment(from: center, to: ratioPoint, width: lineWidth, color: guideColor, in: encoder)

        // Keep the guide circle in the same coordinate space as its handles.
        // This makes its radius exactly the imported center-to-axis distance
        // after the viewport transform, including non-uniform display scale.
        let axis = axisEnd - center
        let radius = max(1, length(axis))
        drawScreenCircle(centeredAt: center, radius: radius, color: SIMD4<Float>(0.35, 0.35, 0.35, 0.55), in: encoder)
        drawScreenFilledCircle(centeredAt: center, radius: 12, color: SIMD4<Float>(0.12, 0.12, 0.12, 0.9), in: encoder)
        drawScreenFilledCircle(centeredAt: center, radius: 9, color: SIMD4<Float>(1, 1, 1, 1), in: encoder)
        drawScreenFilledCircle(centeredAt: axisEnd, radius: 10, color: SIMD4<Float>(0.12, 0.12, 0.12, 0.9), in: encoder)
        drawScreenFilledCircle(centeredAt: axisEnd, radius: 7, color: SIMD4<Float>(1, 1, 1, 1), in: encoder)
        drawScreenFilledCircle(centeredAt: ratioPoint, radius: 10, color: SIMD4<Float>(0.12, 0.12, 0.12, 0.9), in: encoder)
        drawScreenFilledCircle(centeredAt: ratioPoint, radius: 7, color: SIMD4<Float>(1, 0.2, 0.55, 1), in: encoder)
    }

    private func drawScreenCircle(
        centeredAt center: SIMD2<Float>,
        radius: Float,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder
    ) {
        let segments = 32
        var vertices: [Vertex] = []
        vertices.reserveCapacity(segments * 2)
        for index in 0..<segments {
            let a0 = Float(index) / Float(segments) * 2 * .pi
            let a1 = Float(index + 1) / Float(segments) * 2 * .pi
            vertices.append(Vertex(position: SIMD2<Float>(center.x + cos(a0) * radius, center.y + sin(a0) * radius), color: color))
            vertices.append(Vertex(position: SIMD2<Float>(center.x + cos(a1) * radius, center.y + sin(a1) * radius), color: color))
        }
        drawVertices(vertices, primitive: .line, in: encoder)
    }

    private func drawScreenFilledCircle(
        centeredAt center: SIMD2<Float>,
        radius: Float,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder
    ) {
        let segments = 24
        var vertices: [Vertex] = []
        vertices.reserveCapacity(segments * 3)
        for index in 0..<segments {
            let a0 = Float(index) / Float(segments) * 2 * .pi
            let a1 = Float(index + 1) / Float(segments) * 2 * .pi
            vertices.append(Vertex(position: center, color: color))
            vertices.append(Vertex(position: SIMD2<Float>(center.x + cos(a0) * radius, center.y + sin(a0) * radius), color: color))
            vertices.append(Vertex(position: SIMD2<Float>(center.x + cos(a1) * radius, center.y + sin(a1) * radius), color: color))
        }
        drawVertices(vertices, primitive: .triangle, in: encoder)
    }

    private func drawScreenSegment(
        from start: SIMD2<Float>,
        to end: SIMD2<Float>,
        width: Float,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder
    ) {
        let delta = end - start
        let length = max(simd_length(delta), 0.0001)
        let normal = SIMD2<Float>(-delta.y / length, delta.x / length) * (width * 0.5)
        drawVertices(
            [
                Vertex(position: start - normal, color: color),
                Vertex(position: start + normal, color: color),
                Vertex(position: end - normal, color: color),
                Vertex(position: end + normal, color: color)
            ],
            primitive: .triangleStrip,
            in: encoder
        )
    }

    private func drawScreenRect(
        centeredAt center: SIMD2<Float>,
        side: Float,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder
    ) {
        let half = side * 0.5
        drawVertices(
            [
                Vertex(position: SIMD2<Float>(center.x - half, center.y - half), color: color),
                Vertex(position: SIMD2<Float>(center.x + half, center.y - half), color: color),
                Vertex(position: SIMD2<Float>(center.x - half, center.y + half), color: color),
                Vertex(position: SIMD2<Float>(center.x + half, center.y + half), color: color)
            ],
            primitive: .triangleStrip,
            in: encoder
        )
    }

    private func drawNodeSequence(
        _ nodes: [RenderNode],
        ancestry: [RenderNode],
        clipDepth: Int,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        overlay: CanvasMetalInteractionOverlay,
        excludedNodeIDs: Set<NodeID> = [],
        backdropSource: BackdropSource? = nil,
        backdropOnly: Bool = false,
        drawChildren: Bool = true,
        allowCulling: Bool = false,
        completeRender: Bool = false
    ) {
        var currentClipDepth = clipDepth
        var clipScopes: [ClipScope] = []

        for node in nodes {
            if excludedNodeIDs.contains(node.id) { continue }
            let displayNode = previewNode(for: node, ancestry: ancestry, overlay: overlay)

            // Masks are normally handled outside drawNodeTree so they can
            // update stencil without painting their own color. Keep the
            // visibility contract at this branch too; otherwise an invisible
            // mask can still affect every following sibling in the clip
            // scope.
            guard displayNode.visibility else { continue }

            // A clipping mask is normally only a stencil source, but Sketch
            // also preserves a visible fill on some masks. Paint that fill
            // before opening the stencil so it is not rejected by the new
            // stencil reference, then use the same geometry for clipping.
            if displayNode.isMask {
                drawMaskFills(
                    for: displayNode,
                    nodeOpacity: effectiveOpacity(for: displayNode, ancestry: ancestry),
                    blendMode: displayNode.blendMode,
                    transformChain: ancestry + [displayNode],
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
                guard drawMaskGeometryToStencil(
                    for: displayNode,
                    ancestry: ancestry,
                    stencilDepth: currentClipDepth,
                    mode: .increment,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                ) else { continue }
                clipScopes.append(ClipScope(node: node, ancestry: ancestry))
                currentClipDepth += 1
                continue
            }

            drawNodeTree(
                displayNode,
                ancestry: ancestry,
                clipDepth: currentClipDepth,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale,
                overlay: overlay,
                excludedNodeIDs: excludedNodeIDs,
                backdropSource: backdropSource,
                backdropOnly: backdropOnly,
                drawChildren: drawChildren,
                allowCulling: allowCulling,
                completeRender: completeRender
            )

        }

        for scope in clipScopes.reversed() {
            guard drawMaskGeometryToStencil(
                for: scope.node,
                ancestry: scope.ancestry,
                stencilDepth: currentClipDepth - 1,
                mode: .decrement,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            ) else { continue }
            currentClipDepth -= 1
        }
    }

    private func drawNodeTree(
        _ node: RenderNode,
        ancestry: [RenderNode],
        clipDepth: Int,
        suppressOwnImageEffects: Bool = false,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        overlay: CanvasMetalInteractionOverlay,
        excludedNodeIDs: Set<NodeID> = [],
        backdropSource: BackdropSource? = nil,
        backdropOnly: Bool = false,
        drawChildren: Bool = true,
        allowCulling: Bool = false,
        completeRender: Bool = false
    ) {
        // Sketch masks are ordering primitives. They are rasterized only by
        // drawMaskGeometryToStencil, never as a color draw. Keep this guard
        // at the common tree entry so cached/static and live paths cannot
        // accidentally paint a mask's source geometry into the drawable.
        guard node.visibility, !node.isMask else { return }
        let previousClipStencilDepth = activeClipStencilDepth
        activeClipStencilDepth = clipDepth
        defer { activeClipStencilDepth = previousClipStencilDepth }
        perfNodeVisits += 1
        // The backdrop source must contain the scene behind a Glass node, not
        // the node's own text and children. Those foreground elements are
        // redrawn after the Glass overlay pass.
#if DEBUG
#endif
        let transformChain = ancestry + [node]
        let nodeOpacity = effectiveOpacity(for: node, ancestry: ancestry)
        let blendMode = node.blendMode
        let effects = node.effects.filter(\.enabled)
        let imageEffects = effects.filter { $0.kind.isLayerImageEffect }

        // A layer effect is composited as a texture and returns early below.
        // Restore the content stencil state before taking that branch: a
        // preceding Sketch clipping-mask sibling leaves the encoder in its
        // stencil-write state.  Without this transition, a blurred child is
        // sampled and composited outside the mask that contains it.
        flushGeometryBatch(in: encoder)
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(UInt32(max(clipDepth, 0)))

#if DEBUG
        if Self.verboseTraceEnabled && (node.name == "Glassmorphism" || node.name == "Dept") {
            let effectSummary = effects.map {
                "\($0.kind.rawValue)(blur=\($0.blur),offset=\($0.offsetX),\($0.offsetY),opacity=\($0.opacity))"
            }.joined(separator: ",")
            let strokeSummary = node.strokes.filter(\.enabled).map {
                "width=\($0.width),position=\($0.position.rawValue),gradient=\($0.gradient != nil)"
            }.joined(separator: ";")
            let route = imageEffects.isEmpty
                ? (effects.contains(where: { $0.kind.isBackdropEffect }) ? "backdrop" : "normal")
                : "layerTexture"
            print("[EffectTrace] node=\(node.name) route=\(route) effects=[\(effectSummary)] strokes=[\(strokeSummary)]")
            if node.name == "Dept" {
                let mesh = geometryCache.mesh(for: node)
                print("[DeptTrace] fills=\(node.fills.filter(\.enabled).count) strokes=\(node.strokes.filter(\.enabled).count) " +
                      "meshTriangles=\(mesh.triangles.count) meshClosed=\(mesh.isClosed) " +
                      "bounds=(\(node.bounds.minX),\(node.bounds.minY),\(node.bounds.maxX),\(node.bounds.maxY))")
            }
        }
#endif

        if !backdropOnly && !suppressOwnImageEffects,
           !imageEffects.isEmpty,
           let rendered = renderedEffectTexture(
            for: node,
            ancestry: ancestry,
            viewport: viewport,
            pixelScale: pixelScale
           ) {
            drawTexture(
                rendered.texture,
                in: rendered.bounds,
                // Layer blur is evaluated before the layer-wide opacity. The
                // offscreen pass renders the source at full opacity; apply
                // Sketch's serialized layer opacity only when compositing the
                // blurred result back into the drawable.
                opacity: Double(nodeOpacity),
                flippedHorizontally: false,
                flippedVertically: false,
                adjustments: nil,
                premultipliedAlpha: true,
                blendMode: blendMode,
                transformChain: [],
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }

        let backdrop = node.effects.first(where: { $0.enabled && $0.kind.isBackdropEffect })
        if let backdropSource, let backdrop {
            let backdropResources = backdropFillResources(for: node)
            let backdropMesh = backdropOwnMesh(for: node)
            // Never use a container's bounds as backdrop geometry. A group or
            // symbol instance may have a large frame but no serialized shape;
            // that frame is not a valid backdrop mask and produces the purple
            // rectangular block seen behind the chart.
            if let backdropMesh {
                drawShadowEffects(
                    for: node,
                    mesh: backdropMesh,
                    nodeOpacity: nodeOpacity,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
            let drewClip = drawBackdropClipGeometry(
                for: node,
                ancestry: ancestry,
                stencilDepth: clipDepth,
                mode: .increment,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            if drewClip {
                    flushGeometryBatch(in: encoder)
                    encoder.setDepthStencilState(contentStencilState)
                    encoder.setStencilReferenceValue(UInt32(clipDepth + 1))
                    drawTexture(
                        backdropSource.texture,
                        in: node.bounds,
                        opacity: 1,
                        flippedHorizontally: false,
                        flippedVertically: false,
                        adjustments: nil,
                        blendMode: "normal",
                        transformChain: transformChain,
                        backdropEffect: backdrop,
                        backdropSourceBounds: backdropSource.viewport.visibleDocumentRect,
                        backdropFills: backdropResources.fills,
                        backdropFillTextures: backdropResources.textures,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                    if let backdropMesh {
                        drawNodeStrokes(
                            node,
                            blendMode: blendMode,
                            nodeOpacity: nodeOpacity,
                            transformChain: transformChain,
                            mesh: backdropMesh,
                            in: encoder,
                            viewport: viewport,
                            pixelScale: pixelScale
                        )
                        drawInnerShadowEffects(
                            for: node,
                            mesh: backdropMesh,
                            nodeOpacity: nodeOpacity,
                            blendMode: blendMode,
                            transformChain: transformChain,
                            in: encoder,
                            viewport: viewport,
                            pixelScale: pixelScale
                        )
                    }
                    drawBackdropClipGeometry(
                        for: node,
                        ancestry: ancestry,
                        stencilDepth: clipDepth,
                        mode: .decrement,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
            }
        }

        // A backdrop node is not an ordinary gradient layer. Its fills are
        // material inputs for the Metal backdrop fragment, so never rasterize
        // their black/white source colors as a normal foreground fill.
        if !backdropOnly && backdrop == nil {
        switch node.nodePayload {
        case .group(let group):
            if group.isSketchShapeGroup {
                drawVisualNode(
                    node,
                    blendMode: blendMode,
                    nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            } else if !node.fills.isEmpty || !node.strokes.isEmpty || !node.effects.isEmpty {
                drawContainerAppearance(
                    node,
                    blendMode: blendMode,
                    nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        case .symbolInstance:
            if !node.fills.isEmpty || !node.strokes.isEmpty || !node.effects.isEmpty {
                drawContainerAppearance(
                    node,
                    blendMode: blendMode,
                    nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        case .artboard(let artboard):
            let mesh = geometryCache.mesh(for: node)
            if !mesh.isEmpty {
                drawShadowEffects(
                    for: node,
                    mesh: mesh,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
            if artboard.backgroundEnabled {
                drawFilledRect(
                    node.bounds,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color(fromHex: artboard.backgroundColor, alpha: nodeOpacity),
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
            // A meta-listed Sketch group can be the page Artboard while
            // retaining its serialized group fill. Keep that fill as the
            // group's own appearance; it is not an opaque Artboard
            // background. The mask sibling paints its own serialized fill
            // before opening the stencil for the following image.
            if !artboard.backgroundEnabled {
                drawArtboardGroupFills(
                    for: node,
                    nodeOpacity: nodeOpacity,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
            if !mesh.isEmpty {
                drawNodeStrokes(
                    node,
                    blendMode: blendMode,
                    nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                    mesh: mesh,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
                drawInnerShadowEffects(
                    for: node,
                    mesh: mesh,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        case .section:
            drawStrokedRect(
                node.bounds,
                blendMode: blendMode,
                transformChain: transformChain,
                color: SIMD4<Float>(0.55, 0.64, 0.76, Float(0.6 * nodeOpacity)),
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .slice:
            drawStrokedRect(
                node.bounds,
                blendMode: blendMode,
                transformChain: transformChain,
                color: SIMD4<Float>(0.95, 0.55, 0.16, Float(0.85 * nodeOpacity)),
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .text(let text):
                drawTextNode(
                node,
                text: text,
                blendMode: blendMode,
                nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .image(let image):
                drawImageNode(
                    node,
                    image: image,
                    blendMode: blendMode,
                    nodeOpacity: nodeOpacity,
                    transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        default:
            drawVisualNode(
                node,
                blendMode: blendMode,
                nodeOpacity: nodeOpacity,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
        }

        // A symbol instance is a self-contained paint subtree. Auxiliary
        // effect passes (for example the chart's shadow immediately before a
        // button) can change the encoder's pipeline state, while the flat
        // render path intentionally keeps compiled transforms active and
        // therefore skips the per-node state setup above. Restore the
        // content stencil state at this boundary so a sibling effect cannot
        // make only one symbol's geometry fail the stencil test.
        if case .symbolInstance = node.nodePayload,
           activeCompiledWorldTransforms != nil {
            flushGeometryBatch(in: encoder)
            encoder.setDepthStencilState(contentStencilState)
            encoder.setStencilReferenceValue(UInt32(max(clipDepth, 0)))
        }

        if !drawChildren || node.children.isEmpty { return }

        // A Sketch ShapeGroup owns the paint only when its serialized contour
        // collection produced a valid compound mesh. Single-contour groups
        // are still used by Sketch for independent icon parts (for example a
        // bag handle), so an empty parent mesh must recurse into its path.
        if case .group(let group) = node.nodePayload,
           group.isSketchShapeGroup,
           // A ShapeGroup with no enabled appearance owns no paint of its
           // own. Its child layers remain the serialized paint sources,
           // even when the geometry cache can build an aggregate contour for
           // the group. Do not let that aggregate contour suppress the
           // visible descendants.
           node.fills.contains(where: { $0.enabled })
                || node.strokes.contains(where: { $0.enabled })
                || node.effects.contains(where: { $0.enabled }) {
            // The parent owns the fill and border of the resolved Union.
            // Open operands have no fill mesh, but their strokes are still
            // owned by the ShapeGroup. In particular, a group made solely of
            // open Bezier paths (such as Sketch's bridge cables) has an empty
            // compound mesh and must not lose its inherited border.
            let drawsOpenDescendants = Self.shouldDrawOpenShapePathDescendants(of: node)
            if drawsOpenDescendants {
                drawOpenShapePathDescendants(
                    of: node,
                    ancestry: ancestry,
                    clipDepth: clipDepth,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale,
                    overlay: overlay,
                    excludedNodeIDs: excludedNodeIDs,
                    backdropSource: backdropSource,
                    backdropOnly: backdropOnly,
                    allowCulling: allowCulling,
                    completeRender: completeRender
                )
            }
            // The even-odd ShapeGroup was already rendered through the
            // Metal stencil path above. Asking the general geometry cache
            // whether it has a mesh would force an unnecessary CPU compound
            // tessellation of every operand before we can stop recursion.
            if usesMetalEvenOddStencil(for: node)
                || !geometryCache.mesh(for: node).isEmpty
                || drawsOpenDescendants {
                return
            }
        }

        if shouldClipChildren(of: node), let clipMesh = clipMesh(for: node) {
            drawMeshToStencil(
                clipMesh,
                transformChain: transformChain,
                stencilDepth: clipDepth,
                mode: .increment,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        drawNodeSequence(
                orderedStackChildren(of: node),
                ancestry: transformChain,
                clipDepth: clipDepth + 1,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale,
                overlay: overlay,
                excludedNodeIDs: excludedNodeIDs,
                backdropSource: backdropSource,
                backdropOnly: backdropOnly,
                allowCulling: allowCulling,
                completeRender: completeRender
            )
            drawMeshToStencil(
                clipMesh,
                transformChain: transformChain,
                // `drawMeshToStencil` adds one when closing a mask scope
                // because the pixels were incremented from `clipDepth` to
                // `clipDepth + 1`. Pass the enclosing depth here, just as we
                // do for the opening operation; passing the entered depth
                // leaves the stencil incremented and hides later siblings.
                stencilDepth: clipDepth,
                mode: .decrement,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        } else {
            drawNodeSequence(
                orderedStackChildren(of: node),
                ancestry: transformChain,
                clipDepth: clipDepth,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale,
                overlay: overlay,
                excludedNodeIDs: excludedNodeIDs,
                backdropSource: backdropSource,
                backdropOnly: backdropOnly,
                allowCulling: allowCulling,
                completeRender: completeRender
            )
        }
    }

    private func orderedStackChildren(of node: RenderNode) -> [RenderNode] {
        guard node.stackLayering == .firstOnTop else { return node.children }
        return Array(node.children.reversed())
    }

    /// Returns whether a Sketch ShapeGroup supplies the visible appearance
    /// for one or more open child paths. Kept separate from compound-mesh
    /// creation because open paths intentionally produce no fill triangles.
    static func shouldDrawOpenShapePathDescendants(of node: RenderNode) -> Bool {
        guard case .group(let group) = node.nodePayload,
              group.isSketchShapeGroup,
              node.fills.contains(where: { $0.enabled })
                || node.strokes.contains(where: { $0.enabled })
                || node.effects.contains(where: { $0.enabled }) else {
            return false
        }
        return node.children.contains { child in
            guard case .path(let path) = child.nodePayload else { return false }
            return !path.isClosed
        }
    }

    /// ShapeGroup fill composition only accepts closed contours. Preserve
    /// open descendant paths as independent stroke operations, retaining the
    /// complete transform chain rather than synthesizing their geometry into
    /// the parent mesh.
    private func drawOpenShapePathDescendants(
        of container: RenderNode,
        ancestry: [RenderNode],
        clipDepth: Int,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        overlay: CanvasMetalInteractionOverlay,
        excludedNodeIDs: Set<NodeID>,
        backdropSource: BackdropSource?,
        backdropOnly: Bool,
        allowCulling: Bool,
        completeRender: Bool
    ) {
        for child in container.children where !excludedNodeIDs.contains(child.id) {
            if case .path(let path) = child.nodePayload,
               !path.isClosed {
                // Open operands do not contribute fill geometry. Sketch's
                // ShapeGroup owns the visible union outline, including the
                // open Bézier operands whose own serialized border arrays
                // are disabled. Use the group paint for those operands while
                // preserving each operand's geometry and transform.
                let childMesh = geometryCache.mesh(for: child)
                let childStrokes = child.strokes.filter(\.enabled)
                let strokes = childStrokes.isEmpty
                    ? container.strokes.filter(\.enabled)
                    : childStrokes
                let childOpacity = effectiveOpacity(
                    for: child,
                    ancestry: ancestry + [container]
                )
                let childAncestry = ancestry + [container, child]
                for stroke in strokes {
                    drawStroke(
                        stroke,
                        nodeOpacity: childOpacity,
                        mesh: childMesh,
                        blendMode: stroke.blendMode == "normal" ? child.blendMode : stroke.blendMode,
                        transformChain: childAncestry,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
            } else if !child.children.isEmpty {
                drawOpenShapePathDescendants(
                    of: child,
                    ancestry: ancestry + [child],
                    clipDepth: clipDepth,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale,
                    overlay: overlay,
                    excludedNodeIDs: excludedNodeIDs,
                    backdropSource: backdropSource,
                    backdropOnly: backdropOnly,
                    allowCulling: allowCulling,
                    completeRender: completeRender
                )
            }
        }
    }


    private func drawArtboardGroupFills(
        for node: RenderNode,
        nodeOpacity: Double,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let mesh = geometryCache.mesh(for: node)
        guard !mesh.triangles.isEmpty else { return }
        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawMaskFills(
        for node: RenderNode,
        nodeOpacity: Double,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard node.isMask else { return }
        let mesh = geometryCache.mesh(for: node)
        guard !mesh.triangles.isEmpty else { return }
        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }


    private func isInteractiveRender(_ overlay: CanvasMetalInteractionOverlay) -> Bool {
        !overlay.pendingBoundsByNodeID.isEmpty
            || !overlay.pendingPathByNodeID.isEmpty
            || overlay.marqueeRect != nil
            || (overlay.isInteractionActive && !overlay.activeAlignmentGuides.isEmpty
                && (!overlay.pendingBoundsByNodeID.isEmpty || !overlay.pendingPathByNodeID.isEmpty || overlay.marqueeRect != nil))
    }

    private func drawTextNode(
        _ node: RenderNode,
        text: TextData,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard let texture = textTexture(for: node, text: text, pixelScale: pixelScale) else { return }
        let destinationWidth = text.isFixedWidth
            ? node.bounds.size.width
            : max(node.bounds.size.width, Double(texture.width) / Double(max(pixelScale.x, 1)))
        let destinationOriginX: Double
        if text.isFixedWidth || destinationWidth <= node.bounds.size.width {
            destinationOriginX = node.bounds.origin.x
        } else {
            // Point-text overrides keep the source text frame as an anchor.
            // When an override grows beyond that frame, Sketch expands the
            // rendered glyphs around the paragraph alignment anchor instead
            // of letting the new texture grow only to the right.
            switch text.horizontalAlignment {
            case .left, .justified:
                destinationOriginX = node.bounds.origin.x
            case .center:
                destinationOriginX = node.bounds.origin.x + node.bounds.size.width * 0.5 - destinationWidth * 0.5
            case .right:
                destinationOriginX = node.bounds.maxX - destinationWidth
            }
        }
        let destination = Rect2D(
            origin: Point2D(x: destinationOriginX, y: node.bounds.origin.y),
            size: Size2D(width: destinationWidth, height: node.bounds.size.height)
        )
        // Keep the blend mode declared by Sketch. Text and private-use icon
        // glyphs are part of the document appearance, not a special-case
        // overlay that may silently discard the source blend semantics.
        let textBlendMode = blendMode
        drawTextureShadowEffects(
            texture,
            in: destination,
            node: node,
            blendMode: textBlendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
        drawTexture(
            texture,
            in: destination,
            opacity: nodeOpacity,
            flippedHorizontally: false,
            flippedVertically: true,
            adjustments: nil,
            premultipliedAlpha: true,
            blendMode: textBlendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
    }

    private func drawImageNode(
        _ node: RenderNode,
        image: ImageData,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard let texture = imageTexture(for: image) else { return }
        let destination = imageDestinationRect(for: image.contentMode, texture: texture, bounds: node.bounds.normalized)
        let nodeBounds = node.bounds.normalized
        // Fill/crop scales the source beyond the layer bounds. Express the
        // covered portion as UVs and keep the quad clipped to the layer; an
        // oversized quad would otherwise leak the image beyond its crop.
        let drawBounds: Rect2D
        let textureCoordinates: Rect2D?
        switch image.contentMode {
        case .fill, .crop:
            drawBounds = nodeBounds
            textureCoordinates = Rect2D(
                origin: Point2D(
                    x: (nodeBounds.minX - destination.minX) / max(destination.size.width, 0.0001),
                    y: (nodeBounds.minY - destination.minY) / max(destination.size.height, 0.0001)
                ),
                size: Size2D(
                    width: nodeBounds.size.width / max(destination.size.width, 0.0001),
                    height: nodeBounds.size.height / max(destination.size.height, 0.0001)
                )
            )
        default:
            drawBounds = destination
            textureCoordinates = nil
        }
        // Sketch bitmap layers can carry an enabled solid style fill. The
        // bitmap provides coverage while that fill supplies the displayed
        // color (for example, Steam's dark source logo is serialized with a
        // white fill for its light-theme instance). Preserve that semantic in
        // the Metal texture pass instead of silently dropping the fill.
        let bitmapFill = node.fills.first { fill in
            fill.enabled && fill.kind == .solid
        }
        let bitmapTint = bitmapFill.map {
            color(from: $0.color, alphaMultiplier: $0.opacity)
        }
        drawTextureShadowEffects(
            texture,
            in: drawBounds,
            node: node,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
        drawTexture(
            texture,
            in: drawBounds,
            opacity: nodeOpacity,
            flippedHorizontally: image.flippedHorizontally,
            flippedVertically: image.flippedVertically,
            adjustments: image.adjustments,
            tintColor: bitmapTint,
            alphaMask: bitmapTint != nil,
            textureCoordinates: textureCoordinates,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
    }

    private func drawVisualNode(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
#if DEBUG
        if Self.verboseTraceEnabled && (node.name == "Wifi" || node.name == "Mobile Signal") {
            let mesh = geometryCache.mesh(for: node)
            let fills = node.fills.filter(\.enabled).map { fill in
                switch fill.color {
                case .hex(let value): return value
                case .rgba(let red, let green, let blue, let alpha):
                    return String(format: "rgba(%.3f,%.3f,%.3f,%.3f)", red, green, blue, alpha)
                }
            }
            let page = renderPacketsPageID?.rawValue.uuidString ?? "unknown"
            print("[CanvasStatus] page=\(page) node=\(node.name) fills=\(fills) triangles=\(mesh.triangles.count) opacity=\(nodeOpacity)")
        }
#endif
        if case .rectangle = node.nodePayload {
            drawRectangleNode(
                node,
                blendMode: blendMode,
                nodeOpacity: nodeOpacity,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }
        if usesMetalEvenOddStencil(for: node) {
            drawEvenOddShapeGroup(
                node,
                blendMode: blendMode,
                nodeOpacity: nodeOpacity,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }
        let mesh = geometryCache.mesh(for: node)
        guard !mesh.isEmpty else { return }
        let fillMesh = geometryCache.mesh(for: node, fill: true)
#if DEBUG
        if (node.name == "Oval" || node.name == "Oval Copy 3" || node.name == "Oval Copy 5"),
           !printedOvalTraceIDs.contains(node.id) {
            printedOvalTraceIDs.insert(node.id)
            let world = activeCompiledWorldTransforms?[node.id]
            let contour = mesh.contours.first ?? []
            let contourLength: Double = contour.indices.reduce(0) { total, index in
                let next = contour[(index + 1) % contour.count]
                let point = contour[index]
                return total + hypot(next.x - point.x, next.y - point.y)
            }
            let strokeSummary = node.strokes.enumerated().map { index, stroke in
                "stroke[\(index)] enabled=\(stroke.enabled) color=\(stroke.color) width=\(stroke.width) position=\(stroke.position) dash=\(stroke.dashLength) gap=\(stroke.gapLength) gapMatchesDash=\(stroke.gapMatchesDash)"
            }.joined(separator: " | ")
            print("[OvalTrace] name=\(node.name) id=\(node.id) bounds=\(node.bounds) localRotation=\(node.transform.rotation) localScale=\(node.transform.scale) world=\(String(describing: world)) contourPoints=\(contour.count) contourStart=\(String(describing: contour.first)) contourLength=\(contourLength) \(strokeSummary)")
        }
#endif
        drawShadowEffects(
            for: node,
            mesh: mesh,
            nodeOpacity: nodeOpacity,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )

        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled && !fillMesh.triangles.isEmpty {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: fillMesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }

        for stroke in node.strokes where stroke.enabled {
            drawStroke(
                stroke,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                // A border has its own Sketch graphics context.  Only use
                // the node mode when the border has no explicit mode, just
                // like fills do above.  Passing the node mode unconditionally
                // made an imported border's blend mode disappear at render
                // time even though it was present in the model and inspector.
                blendMode: stroke.blendMode == "normal" ? blendMode : stroke.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }

        drawInnerShadowEffects(
            for: node,
            mesh: mesh,
            nodeOpacity: nodeOpacity,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
        // Keep icon geometry at a stable Metal command boundary. Without this
        // boundary, adjacent vector batches can inherit the wrong cached
        // stencil/paint state during static ICB replay.
        if isCapturingStaticScene, node.name == "Calendar" {
            flushGeometryBatch(in: encoder)
        }
    }

    /// Sketch `style.windingRule: 1` is an even-odd fill over the complete
    /// ShapeGroup contour collection. Toggle one reserved stencil bit for
    /// every operand, paint only where that bit is set, then toggle it back.
    /// This is GPU raster composition of the serialized rule; it never
    /// classifies contours as holes from their direction or containment.
    private func drawEvenOddShapeGroup(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let mesh = geometryCache.evenOddOperands(for: node)
        guard !mesh.triangles.isEmpty else { return }
        let vertices = mesh.triangles.flatMap { triangle in
            [
                vertex(from: triangle.a, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.b, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.c, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale)
            ]
        }
        let clipReference = UInt32(max(activeClipStencilDepth, 0))
        func toggleParity() {
            if isCapturingStaticScene {
                flushGeometryBatch(in: encoder)
                cachedDraws.append(.stencil(vertices: vertices, mode: .evenOddToggle, depth: activeClipStencilDepth))
                return
            }
            flushGeometryBatch(in: encoder)
            encoder.setDepthStencilState(evenOddToggleStencilState)
            encoder.setStencilReferenceValue(clipReference)
            drawVertices(vertices, primitive: .triangle, in: encoder, pipelineState: stencilPipelineState)
            flushGeometryBatch(in: encoder)
        }

        toggleParity()
        if isCapturingStaticScene {
            staticCaptureUsesEvenOddStencil = true
        } else {
            encoder.setDepthStencilState(evenOddContentStencilState)
            encoder.setStencilReferenceValue(clipReference | 0x80)
        }
        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
        flushGeometryBatch(in: encoder)
        staticCaptureUsesEvenOddStencil = false
        toggleParity()
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(clipReference)
    }

    private func usesMetalEvenOddStencil(for node: RenderNode) -> Bool {
        guard case let .group(group) = node.nodePayload,
              group.isSketchShapeGroup,
              group.sketchWindingRule == 1,
              // Small glyph groups are inexpensive to tessellate exactly as
              // one compound mesh. Keep that proven path for their compact,
              // often self-touching outlines; reserve GPU parity composition
              // for the large exported collections where CPU tessellation is
              // the actual bottleneck. This changes no Sketch fill rule.
              node.children.count > 128,
              node.fills.contains(where: { $0.enabled }),
              node.strokes.allSatisfy({ !$0.enabled }),
              node.effects.allSatisfy({ !$0.enabled }) else {
            return false
        }
        func hasExplicitBoolean(_ node: RenderNode) -> Bool {
            let operation: Int?
            if let layerOperation = node.booleanOperation {
                operation = layerOperation
            } else {
                switch node.nodePayload {
                case .path(let path): operation = path.booleanOperation
                case .rectangle(let rectangle): operation = rectangle.booleanOperation
                case .group(let group): operation = group.sketchBooleanOperation
                default: operation = nil
                }
            }
            if let operation, (0...3).contains(operation) { return true }
            return node.children.contains(where: hasExplicitBoolean)
        }
        return !hasExplicitBoolean(node)
    }

    private func drawContainerAppearance(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let mesh = containerMesh(for: node)
        // A group/symbol frame is layout data, not paint geometry. If the
        // serialized node has no own shape, its appearance belongs to its
        // children and must not be synthesized from node.bounds.
        guard !mesh.isEmpty else { return }
        drawShadowEffects(
            for: node,
            mesh: mesh,
            nodeOpacity: nodeOpacity,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
        for stroke in node.strokes where stroke.enabled {
            drawStroke(
                stroke,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                blendMode: stroke.blendMode == "normal" ? blendMode : stroke.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
        drawInnerShadowEffects(
            for: node,
            mesh: mesh,
            nodeOpacity: nodeOpacity,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
    }

    private func containerMesh(for node: RenderNode) -> GeometryMesh {
        // Container appearance and backdrop clipping must use the node's
        // serialized geometry whenever it has one. In particular, a
        // Rectangle carries its corner radius in its payload; falling
        // through to the generic bounds rectangle turns a rounded glass
        // layer into a rectangular stencil.
        switch node.nodePayload {
        case .rectangle, .ellipse, .path:
            return geometryCache.mesh(for: node)
        default:
            break
        }

        let cornerRadius: Double
        let cornerStyle: RectangleData.CornerStyle
        let cornerSmoothing: Double
        switch node.nodePayload {
        case .symbolInstance(let symbol):
            cornerRadius = symbol.cornerRadius
            cornerStyle = symbol.cornerStyle
            cornerSmoothing = symbol.cornerSmoothing
        case .group(let group):
            cornerRadius = group.cornerRadius
            cornerStyle = group.cornerStyle
            cornerSmoothing = group.cornerSmoothing
        default:
            cornerRadius = 0
            cornerStyle = .rounded
            cornerSmoothing = 0.6
        }
        guard cornerRadius > 0 else { return GeometryMesh() }
        return GeometryBuilder.rectangleMesh(
            for: node.bounds,
            rectangle: RectangleData(
                cornerStyle: cornerStyle,
                cornerRadius: cornerRadius,
                cornerSmoothing: cornerSmoothing
            )
        )
    }

    /// Backdrop clipping must use serialized shape geometry. It intentionally
    /// has no generic bounds-rectangle fallback: a container frame is not a
    /// visual shape and would paint a rectangular backdrop over its siblings.
    private func backdropOwnMesh(for node: RenderNode) -> GeometryMesh? {
        switch node.nodePayload {
        case .rectangle, .ellipse, .path:
            let mesh = geometryCache.mesh(for: node)
            return mesh.triangles.isEmpty ? nil : mesh
        case .symbolInstance(let symbol):
            guard symbol.cornerRadius > 0 else { return nil }
            return GeometryBuilder.rectangleMesh(
                for: node.bounds,
                rectangle: RectangleData(
                    cornerStyle: symbol.cornerStyle,
                    cornerRadius: symbol.cornerRadius,
                    cornerSmoothing: symbol.cornerSmoothing
                )
            )
        case .group(let group):
            guard group.cornerRadius > 0 else { return nil }
            return GeometryBuilder.rectangleMesh(
                for: node.bounds,
                rectangle: RectangleData(
                    cornerStyle: group.cornerStyle,
                    cornerRadius: group.cornerRadius,
                    cornerSmoothing: group.cornerSmoothing
                )
            )
        default:
            return nil
        }
    }

    /// Writes only actual shape nodes into the backdrop stencil. This lets a
    /// container effect follow its serialized child geometry without treating
    /// text, images, or a group frame as a rectangle.
    @discardableResult
    private func drawBackdropClipGeometry(
        for node: RenderNode,
        ancestry: [RenderNode],
        stencilDepth: Int,
        mode: ClipStencilMode,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> Bool {
        guard node.visibility else { return false }
        let transformChain = ancestry + [node]
        var drewGeometry = false
        if let mesh = backdropOwnMesh(for: node) {
            drawMeshToStencil(
                mesh,
                transformChain: transformChain,
                stencilDepth: stencilDepth,
                mode: mode,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            drewGeometry = true
        } else {
            for child in node.children where child.visibility && !child.isMask {
                drewGeometry = drawBackdropClipGeometry(
                    for: child,
                    ancestry: transformChain,
                    stencilDepth: stencilDepth,
                    mode: mode,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                ) || drewGeometry
            }
        }
        return drewGeometry
    }

    private func drawRectangleNode(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let mesh = geometryCache.mesh(for: node)
        guard !mesh.isEmpty else { return }
        drawShadowEffects(
            for: node,
            mesh: mesh,
            nodeOpacity: nodeOpacity,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )

        for (fillIndex, fill) in node.fills.enumerated() where fill.enabled {
            drawFill(
                fill,
                nodeID: node.id,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                fillBounds: node.bounds,
                blendMode: fill.blendMode == "normal" ? blendMode : fill.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }

        // The cached mesh contains the resolved Sketch-compatible corner geometry.
        drawNodeStrokes(
            node,
            blendMode: blendMode,
            nodeOpacity: nodeOpacity,
            transformChain: transformChain,
            mesh: mesh,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )

        drawInnerShadowEffects(
            for: node,
            mesh: mesh,
            blendMode: blendMode,
            transformChain: transformChain,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
    }

    private func drawNodeStrokes(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let mesh = geometryCache.mesh(for: node)
        guard !mesh.isEmpty else { return }

        drawNodeStrokes(
            node,
            blendMode: blendMode,
            nodeOpacity: nodeOpacity,
            transformChain: transformChain,
            mesh: mesh,
            in: encoder,
            viewport: viewport,
            pixelScale: pixelScale
        )
    }

    private func drawNodeStrokes(
        _ node: RenderNode,
        blendMode: String,
        nodeOpacity: Double,
        transformChain: [RenderNode],
        mesh: GeometryMesh,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        for stroke in node.strokes where stroke.enabled {
            drawStroke(
                stroke,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                blendMode: blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawFill(
        _ fill: FillStyle,
        nodeID: NodeID,
        fillIndex: Int,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        fillBounds: Rect2D,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard !mesh.triangles.isEmpty else { return }
        if (fill.kind == .pattern || fill.kind == .image), let image = fill.pattern.image {
            guard let texture = imageTexture(for: image) else { return }
            // Sketch keeps an image fill's gradient metadata even though the
            // paint is sampled from the bitmap. Its stop alpha is the image
            // fill's internal coverage (the debit-card noise stops are 0.5),
            // and must participate in the final source alpha.
            let imageCoverage = fill.gradient.stops.isEmpty
                ? 1.0
                : fill.gradient.stops.reduce(0.0) { $0 + clamp01($1.opacity) }
                    / Double(fill.gradient.stops.count)
            drawImageFill(
                texture,
                mesh: mesh,
                bounds: fillBounds,
                opacity: fill.opacity * nodeOpacity * imageCoverage,
                blendMode: blendMode,
                patternFillType: fill.pattern.imagePatternFillType,
                patternTileScale: fill.pattern.scale,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }
        if fill.kind == .linearGradient || fill.kind == .radialGradient {
            let isRadial = fill.kind == .radialGradient
            drawGradientFill(
                fill,
                nodeID: nodeID,
                fillIndex: fillIndex,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                bounds: fillBounds,
                blendMode: blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale,
                normalPipeline: isRadial ? radialGradientPipelineState : linearGradientPipelineState,
                blendedPipelines: isRadial ? blendedRadialGradientPipelineStates : blendedLinearGradientPipelineStates
            )
            return
        }
        let premultiply = blendMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "multiply"
        let vertices = mesh.triangles.flatMap { triangle in
            [
                vertex(from: triangle.a, transformChain: transformChain, color: sourceColor(color(for: fill, at: triangle.a, in: fillBounds, opacity: nodeOpacity), premultiplied: premultiply), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.b, transformChain: transformChain, color: sourceColor(color(for: fill, at: triangle.b, in: fillBounds, opacity: nodeOpacity), premultiplied: premultiply), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.c, transformChain: transformChain, color: sourceColor(color(for: fill, at: triangle.c, in: fillBounds, opacity: nodeOpacity), premultiplied: premultiply), viewport: viewport, pixelScale: pixelScale)
            ]
        }
        drawVertices(vertices, primitive: .triangle, in: encoder, blendMode: blendMode)
    }

    private func drawImageFill(
        _ texture: MTLTexture,
        mesh: GeometryMesh,
        bounds: Rect2D,
        opacity: Double,
        blendMode: String,
        patternFillType: Int?,
        patternTileScale: Double,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let normalizedBounds = bounds.normalized
        let width = max(normalizedBounds.size.width, 0.0001)
        let height = max(normalizedBounds.size.height, 0.0001)
        // Sketch image fills serialize three modes: tile (0), fill (1), and
        // stretch (2). Keep the mode in the Metal uniform so the shader can
        // select the matching sampler; compute only the source coordinates
        // here from the imported bounds and image dimensions.
        let imagePatternFillType = UInt32(max(patternFillType ?? 2, 0))
        let imageWidth = max(Double(texture.width), 1)
        let imageHeight = max(Double(texture.height), 1)
        let tileScale = max(patternTileScale, 0.0001)
        let transform = transformChain.last.flatMap { activeCompiledWorldTransforms?[$0.id] }
        let row0 = transform.map { SIMD2<Float>(Float($0.a), Float($0.c)) } ?? SIMD2<Float>(1, 0)
        let row1 = transform.map { SIMD2<Float>(Float($0.b), Float($0.d)) } ?? SIMD2<Float>(0, 1)
        let translation = transform.map { SIMD2<Float>(Float($0.tx), Float($0.ty)) } ?? .zero
        // Sketch serializes color for every Fill. For a Pattern/Image fill
        // the bitmap is the paint; the debit-card fixture proves that using
        // the unrelated fallback color as a tint makes neutral grain brown.
        let tint = SIMD4<Float>(1, 1, 1, Float(clamp01(opacity)))
        let vertices = mesh.triangles.flatMap { triangle in
            [triangle.a, triangle.b, triangle.c].map { point in
                let transformed = transform == nil
                    ? transformedPoint(point, through: transformChain)
                    : point
                let normalizedX = (point.x - normalizedBounds.minX) / width
                let normalizedY = (point.y - normalizedBounds.minY) / height
                let texCoord: SIMD2<Float>
                switch imagePatternFillType {
                case 0:
                    texCoord = SIMD2<Float>(
                        Float((point.x - normalizedBounds.minX) / (imageWidth * tileScale)),
                        Float((point.y - normalizedBounds.minY) / (imageHeight * tileScale))
                    )
                case 1:
                    // Sketch PatternFillType.Fill preserves image aspect
                    // ratio and crops the excess. Stretch is mode 2.
                    let sourceSize = SIMD2<Float>(Float(imageWidth), Float(imageHeight))
                    let boundsSize = SIMD2<Float>(Float(width), Float(height))
                    let coverScale = max(boundsSize.x / sourceSize.x, boundsSize.y / sourceSize.y)
                    let fittedSize = sourceSize * coverScale
                    let localPoint = SIMD2<Float>(Float(point.x - normalizedBounds.minX), Float(point.y - normalizedBounds.minY))
                    texCoord = (localPoint - (boundsSize - fittedSize) * 0.5) / fittedSize
                default:
                    texCoord = SIMD2<Float>(Float(normalizedX), Float(normalizedY))
                }
                return TextureVertex(
                    position: SIMD2<Float>(Float(transformed.x), Float(transformed.y)),
                    texCoord: texCoord,
                    tint: tint,
                    coordinateSpace: 0,
                    transformRow0: row0,
                    transformRow1: row1,
                    transformTranslation: translation
                )
            }
        }
        guard !vertices.isEmpty else { return }
        let pipeline = premultipliedTexturePipelineState
        var uniforms = TextureUniforms(adjustments: nil, alphaMask: false)
        uniforms.imagePatternFillType = imagePatternFillType
        // Negative is an internal marker for the fragment shader's Sketch
        // pattern compositing rule. Tile coordinates are already generated
        // above, so this never changes geometry or sampling scale.
        uniforms.imagePatternTileScale = -Float(tileScale)
        if isCapturingStaticScene {
            // Image fills must participate in the same cached Metal command
            // stream as bitmap nodes; otherwise they vanish after capture.
            flushGeometryBatch(in: encoder)
            cachedDraws.append(.texture(CachedTextureDraw(
                vertices: vertices,
                pipeline: pipeline,
                texture: texture,
                uniforms: uniforms,
                stencilDepth: staticCaptureStencilDepth,
                usesEvenOddStencil: staticCaptureUsesEvenOddStencil
            )))
            return
        }
        flushGeometryBatch(in: encoder)
        if activePipelineState !== pipeline {
            encoder.setRenderPipelineState(pipeline)
            activePipelineState = pipeline
        }
        guard let allocation = allocateFrameVertexBytes(
            vertices,
            length: MemoryLayout<TextureVertex>.stride * vertices.count
        ), let uniformBuffer = device.makeBuffer(
            bytes: [uniforms],
            length: MemoryLayout<TextureUniforms>.stride,
            options: .storageModeShared
        ), let argumentBuffer = device.makeBuffer(
            length: textureArgumentEncoder.encodedLength,
            options: .storageModeShared
        ) else { return }
        textureArgumentEncoder.setArgumentBuffer(argumentBuffer, offset: 0)
        textureArgumentEncoder.setTexture(texture, index: 0)
        textureArgumentEncoder.setSamplerState(samplerState, index: 1)
        textureArgumentEncoder.setSamplerState(patternSamplerState, index: 6)
        textureArgumentEncoder.setBuffer(uniformBuffer, offset: 0, index: 2)
        textureArgumentEncoder.setBuffer(nil, offset: 0, index: 3)
        encoder.setVertexBuffer(allocation.buffer, offset: allocation.offset, index: 0)
        var frameUniforms = activeFrameUniforms
        encoder.setFragmentBytes(&frameUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBuffer(argumentBuffer, offset: 0, index: 0)
        encoder.useResource(texture, usage: .read, stages: .fragment)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    private func drawGradientFill(
        _ fill: FillStyle,
        nodeID: NodeID,
        fillIndex: Int,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        bounds: Rect2D,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>,
        normalPipeline: MTLRenderPipelineState,
        blendedPipelines: [String: MTLRenderPipelineState]
    ) {
        guard !mesh.triangles.isEmpty else { return }
        let stops = Array(fill.gradient.stops.sorted { $0.position < $1.position }.prefix(4))
        guard !stops.isEmpty else { return }
        let sampleColors = stops.map { self.color(from: $0.color, alphaMultiplier: $0.opacity) }
        let fallback = sampleColors.last ?? SIMD4<Float>(1, 1, 1, 1)
        func stop(_ index: Int) -> GradientStop? {
            guard stops.indices.contains(index) else { return nil }
            return stops[index]
        }
        func color(_ index: Int) -> SIMD4<Float> {
            sampleColors.indices.contains(index) ? sampleColors[index] : fallback
        }
        let radialUniforms = RadialGradientUniforms(
            boundsOrigin: SIMD2<Float>(Float(bounds.origin.x), Float(bounds.origin.y)),
            boundsSize: SIMD2<Float>(Float(bounds.size.width), Float(bounds.size.height)),
            gradientFrom: SIMD2<Float>(Float(fill.gradient.fromX), Float(fill.gradient.fromY)),
            gradientTo: SIMD2<Float>(Float(fill.gradient.toX), Float(fill.gradient.toY)),
            ellipseLength: Float(max(fill.gradient.ellipseLength, 0.0001)),
            opacity: Float(clamp01(fill.opacity * nodeOpacity)),
            stopCount: UInt32(stops.count),
            padding: blendMode.lowercased() == "multiply" ? 1 : 0,
            stopPositions: SIMD4<Float>(
                Float(stop(0)?.position ?? 0),
                Float(stop(1)?.position ?? 1),
                Float(stop(2)?.position ?? 1),
                Float(stop(3)?.position ?? 1)
            ),
            stopColor0: color(0),
            stopColor1: color(1),
            stopColor2: color(2),
            stopColor3: color(3)
        )
        let vertices = mesh.triangles.flatMap { triangle in
            [triangle.a, triangle.b, triangle.c].map {
                vertex(
                    from: $0,
                    transformChain: transformChain,
                    color: SIMD4<Float>(1, 1, 1, 1),
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        }
        let key = blendMode.lowercased()
        let pipeline = blendedPipelines[key] ?? normalPipeline
        flushGeometryBatch(in: encoder)
        perfVertices += vertices.count
        perfDrawCalls += 1
        if isCapturingStaticScene {
            cachedDraws.append(.radialGradient(CachedRadialGradientDraw(nodeID: nodeID, fillIndex: fillIndex, vertices: vertices, primitive: .triangle, pipeline: pipeline, uniforms: radialUniforms, stencilDepth: staticCaptureStencilDepth, usesEvenOddStencil: staticCaptureUsesEvenOddStencil)))
            return
        }
        guard let allocation = allocateFrameVertexBytes(vertices, length: MemoryLayout<Vertex>.stride * vertices.count) else { return }
        if activePipelineState !== pipeline {
            encoder.setRenderPipelineState(pipeline)
            activePipelineState = pipeline
        }
        encoder.setVertexBuffer(allocation.buffer, offset: allocation.offset, index: 0)
        var fragmentUniforms = radialUniforms
        encoder.setFragmentBytes(&fragmentUniforms, length: MemoryLayout<RadialGradientUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    private func drawShadowEffects(
        for node: RenderNode,
        mesh: GeometryMesh,
        nodeOpacity: Double? = nil,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let nodeOpacity = nodeOpacity ?? effectiveOpacity(for: node)
        // A border-only Sketch shape is shadowed from its painted border, not
        // from the closed fill geometry used to triangulate the path. Using
        // the triangulated oval here creates a full circular halo behind a
        // dashed border, which is exactly the artifact visible on the pink
        // Acquisition segment.
        let strokeOnly = !node.fills.contains(where: { $0.enabled })
        for effect in node.effects where effect.enabled && effect.kind == .shadow {
            drawShadow(
                effect,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                strokes: node.strokes,
                strokeOnly: strokeOnly,
                blendMode: effect.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawInnerShadowEffects(
        for node: RenderNode,
        mesh: GeometryMesh,
        nodeOpacity: Double? = nil,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard mesh.isClosed else { return }
        let nodeOpacity = nodeOpacity ?? effectiveOpacity(for: node)
        for effect in node.effects where effect.enabled && effect.kind == .innerShadow {
            drawInnerShadow(
                effect,
                nodeOpacity: nodeOpacity,
                mesh: mesh,
                blendMode: effect.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawTextureShadowEffects(
        _ texture: MTLTexture,
        in rect: Rect2D,
        node: RenderNode,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let nodeOpacity = effectiveOpacity(for: node)
        for effect in node.effects where effect.enabled && effect.kind == .shadow {
            drawTextureShadow(
                texture,
                in: rect,
                effect: effect,
                nodeOpacity: nodeOpacity,
                blendMode: effect.blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawTextureShadow(
        _ texture: MTLTexture,
        in rect: Rect2D,
        effect: EffectStyle,
        nodeOpacity: Double,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let baseRect = expandedRect(rect, by: boundedSpread(effect.spread, in: rect))
        for sample in blurSamples(radius: effect.blur) {
            let color = color(from: effect.color, alphaMultiplier: effect.opacity * nodeOpacity * sample.weight)
            let shadowRect = offsetRect(
                baseRect,
                by: Point2D(
                    x: effect.offsetX + sample.offset.x,
                    y: effect.offsetY + sample.offset.y
                )
            )
            drawTexture(
                texture,
                in: shadowRect,
                opacity: Double(color.w),
                flippedHorizontally: false,
                flippedVertically: false,
                adjustments: nil,
                tintColor: color,
                alphaMask: true,
                blendMode: blendMode,
                transformChain: transformChain,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private struct ShadowMaskTextures {
        var mask: MTLTexture
        var blurredMask: MTLTexture
        var bounds: Rect2D
        var sourceBounds: Rect2D
        var offsetBounds: Rect2D
    }

    private func makeShadowMaskTextures(
        mesh: GeometryMesh,
        effect: EffectStyle,
        inner: Bool,
        transformChain: [RenderNode],
        pixelScale: SIMD2<Float>
    ) -> ShadowMaskTextures? {
        // Keep the source geometry exact. The shadow render range is computed
        // separately below; changing the mesh here would change the object
        // being shadowed and would conflate geometry with blur support.
        let spread = boundedSpread(effect.spread, in: mesh)
        let sourceMesh = inner ? mesh : expandedMesh(mesh, by: spread)
        guard !sourceMesh.triangles.isEmpty else { return nil }
        let worldTriangles = sourceMesh.triangles.map { triangle in
            GeometryTriangle(
                a: transformedPoint(triangle.a, through: transformChain),
                b: transformedPoint(triangle.b, through: transformChain),
                c: transformedPoint(triangle.c, through: transformChain)
            )
        }
        // The blur input is translated in document space before the Gaussian
        // pass. Keep the imported Sketch offset in document coordinates;
        // moving the already blurred UV in the final fragment shader couples
        // the offset to clamp-to-edge and creates hard rectangular bands.
        let offset = Point2D(x: effect.offsetX, y: effect.offsetY)
        let offsetTriangles = worldTriangles.map { triangle in
            GeometryTriangle(
                a: offsetPoint(triangle.a, by: offset),
                b: offsetPoint(triangle.b, by: offset),
                c: offsetPoint(triangle.c, by: offset)
            )
        }
        func boundsOf(_ triangles: [GeometryTriangle]) -> Rect2D? {
            let points = triangles.flatMap { [$0.a, $0.b, $0.c] }
            guard let first = points.first else { return nil }
            var minX = first.x
            var minY = first.y
            var maxX = first.x
            var maxY = first.y
            for point in points.dropFirst() {
                minX = Swift.min(minX, point.x)
                minY = Swift.min(minY, point.y)
                maxX = Swift.max(maxX, point.x)
                maxY = Swift.max(maxY, point.y)
            }
            return Rect2D(
                origin: Point2D(x: minX, y: minY),
                size: Size2D(width: maxX - minX, height: maxY - minY)
            )
        }
        guard let sourceBounds = boundsOf(worldTriangles),
              let offsetBounds = boundsOf(offsetTriangles) else { return nil }
        // The render range must contain both the source shape and the
        // translated blur source. Final inner-shadow alpha is still clipped
        // by sourceAlpha in the fragment shader, so pixels outside the shape
        // cannot become visible shadow.
        let points = (worldTriangles + offsetTriangles).flatMap { [$0.a, $0.b, $0.c] }
        guard let first = points.first else { return nil }
        let padding = inner
            ? max(effect.blur + abs(spread) + 2, 2)
            : max(effect.blur + max(abs(effect.offsetX), abs(effect.offsetY)) + spread + 2, 2)
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in points.dropFirst() {
            minX = Swift.min(minX, point.x)
            minY = Swift.min(minY, point.y)
            maxX = Swift.max(maxX, point.x)
            maxY = Swift.max(maxY, point.y)
        }
        var bounds = Rect2D(
            origin: Point2D(x: minX, y: minY),
            size: Size2D(width: maxX - minX, height: maxY - minY)
        )
        bounds = Rect2D(
            origin: Point2D(x: bounds.minX - padding, y: bounds.minY - padding),
            size: Size2D(width: bounds.size.width + padding * 2, height: bounds.size.height + padding * 2)
        ).normalized
        let width = max(1, Int(ceil(bounds.size.width * Double(max(pixelScale.x, 1)))))
        let height = max(1, Int(ceil(bounds.size.height * Double(max(pixelScale.y, 1)))))
        guard width <= 16_384, height <= 16_384 else { return nil }
        guard let mask = makeShadowTexture(width: width, height: height, usage: [.renderTarget, .shaderRead]),
              let blurred = makeShadowTexture(width: width, height: height, usage: [.shaderRead, .shaderWrite]),
              let depth = makeOffscreenTexture(width: width, height: height, pixelFormat: .depth32Float_stencil8),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let descriptor = makeOffscreenRenderPassDescriptor(colorTexture: mask, depthStencilTexture: depth),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return nil
        }
        perfAuxiliaryCommandBuffers += 1
        var uniforms = Uniforms(
            viewportSize: SIMD2<Float>(Float(width), Float(height)),
            cameraOrigin: SIMD2<Float>(Float(bounds.minX), Float(bounds.minY)),
            cameraScale: SIMD2<Float>(pixelScale.x, pixelScale.y)
        )
        let vertices = worldTriangles.flatMap { triangle in
            [
                Vertex(position: SIMD2<Float>(Float(triangle.a.x), Float(triangle.a.y)), color: SIMD4<Float>(1, 1, 1, 1), coordinateSpace: 0),
                Vertex(position: SIMD2<Float>(Float(triangle.b.x), Float(triangle.b.y)), color: SIMD4<Float>(1, 1, 1, 1), coordinateSpace: 0),
                Vertex(position: SIMD2<Float>(Float(triangle.c.x), Float(triangle.c.y)), color: SIMD4<Float>(1, 1, 1, 1), coordinateSpace: 0)
            ]
        }
        guard let vertexBuffer = device.makeBuffer(bytes: vertices, length: MemoryLayout<Vertex>.stride * vertices.count) else {
            encoder.endEncoding()
            return nil
        }
        encoder.setRenderPipelineState(shadowMaskPipelineState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.endEncoding()

        // The standard unary-image-kernel form is one source mask plus an
        // image-kernel offset. Do not rasterize a second, translated copy of
        // the geometry: that duplicates stroke joins/caps and makes the
        // shadow direction depend on geometry tessellation.
        let blurRadius = max(effect.blur, 0)
        let blurSigma = blurRadius > 0 ? (0.57735 * blurRadius + 0.5) : 0
        let blur = MPSImageGaussianBlur(
            device: device,
            sigma: Float(blurSigma * Double(max(pixelScale.x, pixelScale.y)))
        )
        // MPS defines offset as the source image's position relative to the
        // destination clip rectangle. Therefore the imported Sketch offset
        // maps directly: positive X/Y moves the blurred mask right/down and
        // negative X/Y moves it left/up. Negating this value reverses the
        // shadow direction.
        blur.offset = MPSOffset(
            x: Int(effect.offsetX * Double(max(pixelScale.x, 1))),
            y: Int(effect.offsetY * Double(max(pixelScale.y, 1))),
            z: 0
        )
        // Outside the finite mask domain there is no shape coverage. Clamping
        // would replicate the edge pixel and create a second shadow band at
        // the render-target boundary; zero is the correct image-kernel edge
        // rule for a drop/inset shadow mask.
        blur.edgeMode = .zero
        blur.encode(commandBuffer: commandBuffer, sourceTexture: mask, destinationTexture: blurred)
        commandBuffer.commit()
        return ShadowMaskTextures(
            mask: mask,
            blurredMask: blurred,
            bounds: bounds,
            sourceBounds: sourceBounds,
            offsetBounds: offsetBounds
        )
    }

    private func makeShadowTexture(width: Int, height: Int, usage: MTLTextureUsage) -> MTLTexture? {
        guard width > 0, height > 0,
              width <= 16_384, height <= 16_384 else {
            print("[MetalTexture] rejected shadow texture \(width)x\(height) (maximum 16384)")
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = usage
        return device.makeTexture(descriptor: descriptor)
    }

    private func drawShadowMask(
        _ textures: ShadowMaskTextures,
        effect: EffectStyle,
        nodeOpacity: Double,
        inner: Bool,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let rect = textures.bounds.normalized
        let vertices = [
            TextureVertex(position: SIMD2<Float>(Float(rect.minX), Float(rect.minY)), texCoord: .init(x: 0, y: 0), tint: .init(1, 1, 1, 1)),
            TextureVertex(position: SIMD2<Float>(Float(rect.maxX), Float(rect.minY)), texCoord: .init(x: 1, y: 0), tint: .init(1, 1, 1, 1)),
            TextureVertex(position: SIMD2<Float>(Float(rect.minX), Float(rect.maxY)), texCoord: .init(x: 0, y: 1), tint: .init(1, 1, 1, 1)),
            TextureVertex(position: SIMD2<Float>(Float(rect.maxX), Float(rect.maxY)), texCoord: .init(x: 1, y: 1), tint: .init(1, 1, 1, 1))
        ]
#if DEBUG
        if Self.verboseTraceEnabled && inner {
            print("[InnerShadowTrace] " +
                  "offset=(\(effect.offsetX),\(effect.offsetY)) " +
                  "blurRadius=\(effect.blur) spread=\(effect.spread) " +
                  "bounds=(\(rect.minX),\(rect.minY),\(rect.size.width),\(rect.size.height)) " +
                  "source=(\(textures.sourceBounds.minX),\(textures.sourceBounds.minY),\(textures.sourceBounds.size.width),\(textures.sourceBounds.size.height)) " +
                  "offset=(\(textures.offsetBounds.minX),\(textures.offsetBounds.minY),\(textures.offsetBounds.size.width),\(textures.offsetBounds.size.height)) " +
                  "mask=(\(textures.mask.width)x\(textures.mask.height)) " +
                  "blurred=(\(textures.blurredMask.width)x\(textures.blurredMask.height))")
        }
#endif
        let shadowUniforms = ShadowUniforms(
            color: color(from: effect.color, alphaMultiplier: effect.opacity * nodeOpacity),
            // Offset is applied while rasterizing the source mask, before
            // MPS Gaussian blur. Keep this field for ABI/layout stability.
            sampleOffset: .zero,
            mode: inner ? 1 : 0,
            premultipliedAlpha: effect.blendMode.lowercased() == "multiply" ? 1 : 0
        )
        let shadowPipeline = blendedShadowTexturePipelineStates[effect.blendMode.lowercased()]
            ?? shadowTexturePipelineState
        if isCapturingStaticScene {
            cachedDraws.append(.shadow(CachedShadowDraw(
                vertices: vertices,
                uniforms: shadowUniforms,
                mask: textures.mask,
                blurredMask: textures.blurredMask,
                pipeline: shadowPipeline,
                stencilDepth: staticCaptureStencilDepth
            )))
            return
        }
        guard let vertexAllocation = allocateFrameVertexBytes(vertices, length: MemoryLayout<TextureVertex>.stride * vertices.count),
              let uniformAllocation = allocateFrameBytes(
                [shadowUniforms],
                length: MemoryLayout<ShadowUniforms>.stride
              ),
              let argumentAllocation = allocateFrameBytes(
                [UInt8](repeating: 0, count: shadowArgumentEncoder.encodedLength),
                length: shadowArgumentEncoder.encodedLength,
                alignment: 256
              ) else { return }
        shadowArgumentEncoder.setArgumentBuffer(argumentAllocation.buffer, offset: argumentAllocation.offset)
        shadowArgumentEncoder.setTexture(textures.mask, index: 0)
        shadowArgumentEncoder.setTexture(textures.blurredMask, index: 1)
        shadowArgumentEncoder.setSamplerState(samplerState, index: 2)
        shadowArgumentEncoder.setBuffer(uniformAllocation.buffer, offset: uniformAllocation.offset, index: 3)
        flushGeometryBatch(in: encoder)
        // Shadow composition must use the caller's current clip reference,
        // but never inherit the stencil increment/decrement state used to
        // build that clip. Otherwise an outer shadow can consume the glass
        // mask state and visually merge the foreground with the backdrop.
        encoder.setDepthStencilState(contentStencilState)
        encoder.setRenderPipelineState(shadowPipeline)
        activePipelineState = shadowPipeline
        encoder.setVertexBuffer(vertexAllocation.buffer, offset: vertexAllocation.offset, index: 0)
        encoder.setFragmentBuffer(argumentAllocation.buffer, offset: argumentAllocation.offset, index: 0)
        var frameUniforms = activeFrameUniforms
        encoder.setVertexBytes(&frameUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.useResource(textures.mask, usage: .read, stages: .fragment)
        encoder.useResource(textures.blurredMask, usage: .read, stages: .fragment)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices.count)
    }

    private func drawShadow(
        _ effect: EffectStyle,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        strokes: [StrokeStyle],
        strokeOnly: Bool = false,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        if strokeOnly {
            // Sketch shadows the painted border, not the closed fill. Do not
            // approximate that blur with several translated colored strokes:
            // the discrete samples become visible as multiple ghost edges,
            // especially on the dark dashboard. Rasterize the border into a
            // Metal mask and blur that mask once, exactly like filled shapes.
            for stroke in strokes where stroke.enabled {
                // The mask represents the painted stroke geometry. Dashed
                // strokes are handled by the same geometry builder; the
                // serialized dash is applied by the visible stroke pass and
                // must not be approximated with repeated colored samples.
                let maskWidth = max(0.001, stroke.width + effect.spread * 2)
                let maskMesh = strokeMaskMesh(
                    for: stroke,
                    width: maskWidth,
                    mesh: mesh
                )
                var maskEffect = effect
                maskEffect.spread = 0
                if let textures = makeShadowMaskTextures(
                    mesh: maskMesh,
                    effect: maskEffect,
                    inner: false,
                    transformChain: transformChain,
                    pixelScale: pixelScale
                ) {
                    drawShadowMask(
                        textures,
                        effect: maskEffect,
                        nodeOpacity: nodeOpacity,
                        inner: false,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
            }
            return
        }
        if let textures = makeShadowMaskTextures(
            mesh: mesh,
            effect: effect,
            inner: false,
            transformChain: transformChain,
            pixelScale: pixelScale
        ) {
            drawShadowMask(
                textures,
                effect: effect,
                nodeOpacity: nodeOpacity,
                inner: false,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }
        // Geometry shadows have one implementation: Metal mask rasterization
        // followed by a Gaussian blur and mask subtraction in the fragment
        // pass. Do not silently replace a failed pass with translated colored
        // geometry; that produces the visible nine-band artifact and hides
        // the actual validation/resource failure.
    }

    private func drawOpenPathShadow(
        _ effect: EffectStyle,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        strokes: [StrokeStyle],
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let visibleStrokes = strokes.filter(\.enabled)
        guard !visibleStrokes.isEmpty else { return }
        // Open/dashed shadow coverage must be represented by a dedicated
        // mask pass as well. This legacy stroke-by-stroke approximation is
        // intentionally disabled because it creates multiple offset bands.
        _ = visibleStrokes
    }

    /// Builds a filled Metal mask for the painted portion of a stroke. The
    /// mask is only coverage; color and blur are applied by the shadow render
    /// pass. In particular, a closed Sketch oval can be represented by a
    /// single very long-gap dash pattern. The shadow must follow that painted
    /// dash, not the whole closed contour.
    private func strokeMaskMesh(
        for stroke: StrokeStyle,
        width: Double,
        mesh: GeometryMesh
    ) -> GeometryMesh {
        let positioned = positionedStrokeMesh(for: stroke, mesh: mesh)
        let halfWidth = max(width, 0.001) * 0.5
        var triangles: [GeometryTriangle] = []
        triangles.reserveCapacity(positioned.contours.reduce(0) { $0 + max($1.count, 0) * 2 })

        func appendRun(_ points: [Point2D]) {
            guard points.count >= 2 else { return }
            // Use the same tangent strip as the visible dashed stroke. A
            // per-chord quad plus a circular fan at every tessellation point
            // is not equivalent: it expands the mask at dash boundaries and
            // produces the small extra tabs visible at the two ends.
            var left: [Point2D] = []
            var right: [Point2D] = []
            left.reserveCapacity(points.count)
            right.reserveCapacity(points.count)
            for index in points.indices {
                let point = points[index]
                let previous = points[index == points.startIndex ? index : index - 1]
                let next = points[index == points.index(before: points.endIndex) ? index : index + 1]
                var tangent = SIMD2<Double>(next.x - previous.x, next.y - previous.y)
                if simd_length_squared(tangent) < 0.000001 {
                    tangent = SIMD2<Double>(next.x - point.x, next.y - point.y)
                }
                let tangentLength = max(simd_length(tangent), 0.000001)
                let normal = SIMD2<Double>(-tangent.y / tangentLength, tangent.x / tangentLength) * halfWidth
                left.append(Point2D(x: point.x + normal.x, y: point.y + normal.y))
                right.append(Point2D(x: point.x - normal.x, y: point.y - normal.y))
            }
            for index in 0..<(points.count - 1) {
                triangles.append(GeometryTriangle(a: left[index], b: left[index + 1], c: right[index + 1]))
                triangles.append(GeometryTriangle(a: left[index], b: right[index + 1], c: right[index]))
            }
        }

        for contour in positioned.contours where contour.count >= 2 {
            let segmentCount = positioned.isClosed ? contour.count : contour.count - 1
            guard segmentCount > 0 else { continue }

            if positioned.isClosed && stroke.dashLength > 0 {
                let gapLength = max(
                    stroke.gapMatchesDash ? stroke.dashLength : stroke.gapLength,
                    0.1
                )
                let pattern = [max(stroke.dashLength, 0.1), gapLength]
                var patternIndex = 0
                var patternOffset = 0.0
                var activeRun: [Point2D] = []

                func appendUnique(_ point: Point2D) {
                    if let last = activeRun.last,
                       abs(last.x - point.x) < 0.000001,
                       abs(last.y - point.y) < 0.000001 {
                        return
                    }
                    activeRun.append(point)
                }

                func flushRun() {
                    appendRun(activeRun)
                    activeRun.removeAll(keepingCapacity: true)
                }

                for index in 0..<segmentCount {
                    let from = contour[index]
                    let to = contour[(index + 1) % contour.count]
                    let dx = to.x - from.x
                    let dy = to.y - from.y
                    let length = hypot(dx, dy)
                    guard length > 0.0001 else { continue }
                    let ux = dx / length
                    let uy = dy / length
                    var edgeOffset = 0.0
                    while edgeOffset < length {
                        let remaining = pattern[patternIndex] - patternOffset
                        let chunk = min(length - edgeOffset, remaining)
                        let a = Point2D(x: from.x + ux * edgeOffset, y: from.y + uy * edgeOffset)
                        let b = Point2D(x: from.x + ux * (edgeOffset + chunk), y: from.y + uy * (edgeOffset + chunk))
                        if patternIndex == 0 {
                            appendUnique(a)
                            appendUnique(b)
                        } else {
                            flushRun()
                        }
                        edgeOffset += chunk
                        patternOffset += chunk
                        if patternOffset >= pattern[patternIndex] - 0.000001 {
                            patternOffset = 0
                            patternIndex = (patternIndex + 1) % pattern.count
                        }
                    }
                }
                flushRun()
            } else {
                var run = contour
                if positioned.isClosed, let first = contour.first {
                    run.append(first)
                }
                appendRun(run)
            }
        }
        // A dashed closed contour is no longer closed after it is split into
        // painted runs. Keeping `isClosed == true` makes downstream geometry
        // code add a synthetic closing edge, which produces a small extra
        // block at a dash boundary and gives the shadow the wrong silhouette.
        let maskIsClosed = positioned.isClosed && stroke.dashLength <= 0
        return GeometryMesh(
            contours: positioned.contours,
            triangles: triangles,
            isClosed: maskIsClosed
        )
    }

    private func drawInnerShadow(
        _ effect: EffectStyle,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        if let textures = makeShadowMaskTextures(
            mesh: mesh,
            effect: effect,
            inner: true,
            transformChain: transformChain,
            pixelScale: pixelScale
        ) {
            drawShadowMask(
                textures,
                effect: effect,
                nodeOpacity: nodeOpacity,
                inner: true,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }
        // There is no CPU/geometry approximation for an inner shadow. If the
        // Metal mask pass cannot be built, leave the effect absent so the
        // failure remains observable instead of turning into offset bands.
    }

    private func drawStroke(
        _ stroke: StrokeStyle,
        nodeOpacity: Double,
        mesh: GeometryMesh,
        blendMode: String,
        transformChain: [RenderNode],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let color = color(from: stroke.color, alphaMultiplier: stroke.opacity * nodeOpacity)
        let strokeMesh = positionedStrokeMesh(for: stroke, mesh: mesh)
        let strokeBounds = bounds(for: strokeMesh)?.normalized
        let gradient = stroke.gradient

        func strokeColor(at point: Point2D) -> SIMD4<Float> {
            guard let gradient, let strokeBounds else { return color }
            let start = gradientPoint(gradient.fromX, gradient.fromY, in: strokeBounds)
            let end = gradientPoint(gradient.toX, gradient.toY, in: strokeBounds)
            let axis = SIMD2<Double>(end.x - start.x, end.y - start.y)
            let lengthSquared = max(axis.x * axis.x + axis.y * axis.y, 0.000001)
            let delta = SIMD2<Double>(point.x - start.x, point.y - start.y)
            let position = clamp01((delta.x * axis.x + delta.y * axis.y) / lengthSquared)
            return gradientColor(
                stops: gradient.stops,
                position: position,
                opacity: stroke.opacity * nodeOpacity
            )
        }

        for contour in strokeMesh.contours where contour.count >= 2 {
            if strokeMesh.isClosed && stroke.dashLength > 0 {
                drawDashedClosedStroke(
                    stroke,
                    contour: contour,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
                continue
            }

            // A flattened Bézier is one continuous polyline. Drawing every
            // sampled chord as an independent stroked line applies caps at
            // every sample and disconnects miter/bevel joins, which visibly
            // changes both curved and straight Sketch paths.
            if stroke.dashLength <= 0 {
                // Emit one continuous GPU strip for the complete polyline.
                // Independent quads for each flattened Bézier sample leave
                // antialiased seams on curved borders. The same strip also
                // carries per-vertex colors for gradient strokes.
                drawPolylineStrokeStrip(
                    stroke,
                    points: contour,
                    closed: strokeMesh.isClosed,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    colorAt: gradient.map { _ in strokeColor },
                    in: encoder
                )
                drawPolylineStrokeJoins(
                    stroke,
                    points: contour,
                    closed: strokeMesh.isClosed,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
                if !strokeMesh.isClosed {
                    drawOpenPolylineCaps(
                        stroke,
                        points: contour,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        color: color,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                    drawArrowheads(
                        stroke,
                        points: contour,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        color: color,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
                continue
            }

            // Dash phase is defined over the complete serialized contour.
            // Applying it independently to every flattened Bézier chord
            // restarts the pattern at each sample and makes smooth curves
            // look like a sequence of polygonal wedges.
            if stroke.dashLength > 0 {
                drawDashedOpenStroke(
                    stroke,
                    contour: contour,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
                if !strokeMesh.isClosed {
                    drawArrowheads(
                        stroke,
                        points: contour,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        color: color,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
                continue
            }

            for index in 0..<(contour.count - 1) {
                let from = contour[index]
                let to = contour[index + 1]
                if gradient != nil && stroke.dashLength <= 0 {
                    // Keep the complete edge as one GPU quad. The vertex
                    // color interpolation avoids the overlapping alpha and
                    // visible seams produced by many constant-color segments.
                    drawGradientThickSegment(
                        from: from,
                        to: to,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        width: stroke.width,
                        startColor: strokeColor(at: from),
                        endColor: strokeColor(at: to),
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                } else {
                    drawStrokeSegment(
                        stroke,
                        from: from,
                        to: to,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        color: color,
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                }
            }
            if strokeMesh.isClosed, let first = contour.first, let last = contour.last {
                if gradient != nil && stroke.dashLength <= 0 {
                    drawGradientThickSegment(
                        from: last,
                        to: first,
                        blendMode: blendMode,
                        transformChain: transformChain,
                        width: stroke.width,
                        startColor: strokeColor(at: last),
                        endColor: strokeColor(at: first),
                        in: encoder,
                        viewport: viewport,
                        pixelScale: pixelScale
                    )
                } else {
                    drawStrokeSegment(stroke, from: last, to: first, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
                }
            }

            // A closed Sketch contour already contains the rounded corner
            // geometry. For a gradient stroke, drawing join circles in the
            // stroke's fallback base color introduces a second, non-gradient
            // halo at every tessellation point. The segment quads meet at
            // those points, so leave the gradient edge continuous.
            if gradient == nil {
                drawStrokeJoins(
                    stroke,
                    points: contour,
                    closed: strokeMesh.isClosed,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }

            if !strokeMesh.isClosed {
                drawArrowheads(
                    stroke,
                    points: contour,
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        }
    }

    /// Sketch stores donut/pie segments as dashed closed oval borders. The
    /// dash pattern is defined over the complete closed contour, not reset at
    /// every tessellated edge. Resetting it per edge turns a single dash into
    /// a full ring when the contour is made from many short ellipse segments.
    private func drawDashedClosedStroke(
        _ stroke: StrokeStyle,
        contour: [Point2D],
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard contour.count >= 2, stroke.dashLength > 0 else { return }

        let gapLength = max(stroke.gapMatchesDash ? stroke.dashLength : stroke.gapLength, 0.1)
        var patternIndex = 0
        var patternOffset = 0.0
        let pattern = [max(stroke.dashLength, 0.1), gapLength]

        // Sketch's dashboard arcs are solid-color dashed borders. The
        // serialized gradient metadata belongs to the border style model,
        // but it is not used for these dash segments; interpolating it here
        // changes the three source colors and makes the yellow arc disappear.
        let dashColorAt: (Point2D) -> SIMD4<Float> = { _ in color }

        var activeRun: [Point2D] = []
        func appendUnique(_ point: Point2D) {
            if let last = activeRun.last,
               abs(last.x - point.x) < 0.000001,
               abs(last.y - point.y) < 0.000001 {
                return
            }
            activeRun.append(point)
        }
        func flushRun() {
            guard activeRun.count >= 2 else {
                activeRun.removeAll(keepingCapacity: true)
                return
            }
            drawDashedPolyline(
                activeRun,
                stroke: stroke,
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                colorAt: dashColorAt,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            activeRun.removeAll(keepingCapacity: true)
        }

        for index in 0..<contour.count {
            let from = contour[index]
            let to = contour[(index + 1) % contour.count]
            let dx = to.x - from.x
            let dy = to.y - from.y
            let length = sqrt(dx * dx + dy * dy)
            guard length > 0.000001 else { continue }

            var edgeOffset = 0.0
            while edgeOffset < length {
                let patternRemaining = pattern[patternIndex] - patternOffset
                let chunk = min(length - edgeOffset, patternRemaining)
                let ux = dx / length
                let uy = dy / length
                let a = Point2D(x: from.x + ux * edgeOffset, y: from.y + uy * edgeOffset)
                let b = Point2D(x: from.x + ux * (edgeOffset + chunk), y: from.y + uy * (edgeOffset + chunk))
                if patternIndex == 0 {
                    appendUnique(a)
                    appendUnique(b)
                } else {
                    flushRun()
                }
                edgeOffset += chunk
                patternOffset += chunk
                if patternOffset >= pattern[patternIndex] - 0.000001 {
                    patternOffset = 0
                    patternIndex = (patternIndex + 1) % pattern.count
                }
            }
        }
        flushRun()
    }

    /// Draw an open dashed contour using one continuous arc-length phase.
    /// The contour is already the adaptive Bézier flattening produced by
    /// GeometryBuilder; only the dash boundaries are linearized, never the
    /// source curve itself or each chord independently.
    private func drawDashedOpenStroke(
        _ stroke: StrokeStyle,
        contour: [Point2D],
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard contour.count >= 2, stroke.dashLength > 0 else { return }

        let gapLength = max(stroke.gapMatchesDash ? stroke.dashLength : stroke.gapLength, 0.1)
        let pattern = [max(stroke.dashLength, 0.1), gapLength]
        var patternIndex = 0
        var patternOffset = 0.0
        var activeRun: [Point2D] = []

        func appendUnique(_ point: Point2D) {
            if let last = activeRun.last,
               abs(last.x - point.x) < 0.000001,
               abs(last.y - point.y) < 0.000001 { return }
            activeRun.append(point)
        }
        func flushRun() {
            guard activeRun.count >= 2 else {
                activeRun.removeAll(keepingCapacity: true)
                return
            }
            drawDashedPolyline(
                activeRun,
                stroke: stroke,
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                colorAt: { _ in color },
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            // Round/square caps belong only at dash boundaries.  The strip
            // itself remains one continuous GPU primitive across all curve
            // samples, preventing seams and artificial corners.
            if stroke.lineCap == .round, let first = activeRun.first, let last = activeRun.last {
                let radius = max(stroke.width, 0) * 0.5
                drawFilledCircle(center: first, radius: radius, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
                drawFilledCircle(center: last, radius: radius, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            }
            activeRun.removeAll(keepingCapacity: true)
        }

        for index in 0..<(contour.count - 1) {
            let from = contour[index]
            let to = contour[index + 1]
            let dx = to.x - from.x
            let dy = to.y - from.y
            let length = hypot(dx, dy)
            guard length > 0.000001 else { continue }
            let ux = dx / length
            let uy = dy / length
            var edgeOffset = 0.0
            while edgeOffset < length {
                let remaining = pattern[patternIndex] - patternOffset
                let chunk = min(length - edgeOffset, remaining)
                let a = Point2D(x: from.x + ux * edgeOffset, y: from.y + uy * edgeOffset)
                let b = Point2D(x: from.x + ux * (edgeOffset + chunk), y: from.y + uy * (edgeOffset + chunk))
                if patternIndex == 0 {
                    appendUnique(a)
                    appendUnique(b)
                } else {
                    flushRun()
                }
                edgeOffset += chunk
                patternOffset += chunk
                if patternOffset >= pattern[patternIndex] - 0.000001 {
                    patternOffset = 0
                    patternIndex = (patternIndex + 1) % pattern.count
                }
            }
        }
        flushRun()
    }

    /// Tessellate one active dash as a continuous stroke strip. The dash is
    /// cut only at its two arc-length boundaries (butt caps); tessellation
    /// samples inside the dash share the same strip and therefore cannot
    /// produce per-edge wedges or synthetic circular joins.
    private func drawDashedPolyline(
        _ points: [Point2D],
        stroke: StrokeStyle,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        colorAt: (Point2D) -> SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard points.count >= 2 else { return }
        let halfWidth = max(stroke.width * 0.5, 0.0001)
        var vertices: [Vertex] = []
        vertices.reserveCapacity(points.count * 2)

        for index in points.indices {
            let point = points[index]
            let previous = points[index == points.startIndex ? index : index - 1]
            let next = points[index == points.index(before: points.endIndex) ? index : index + 1]
            var tangent = SIMD2<Double>(next.x - previous.x, next.y - previous.y)
            if simd_length_squared(tangent) < 0.000001 {
                tangent = SIMD2<Double>(next.x - point.x, next.y - point.y)
            }
            let tangentLength = max(simd_length(tangent), 0.000001)
            let normal = SIMD2<Double>(-tangent.y / tangentLength, tangent.x / tangentLength) * halfWidth
            let left = Point2D(x: point.x + normal.x, y: point.y + normal.y)
            let right = Point2D(x: point.x - normal.x, y: point.y - normal.y)
            vertices.append(vertex(from: left, transformChain: transformChain, color: colorAt(left), viewport: viewport, pixelScale: pixelScale))
            vertices.append(vertex(from: right, transformChain: transformChain, color: colorAt(right), viewport: viewport, pixelScale: pixelScale))
        }
        drawVertices(vertices, primitive: .triangleStrip, in: encoder, blendMode: blendMode)
    }

    /// Join two consecutive thick chord segments using the serialized Sketch
    /// join. The inner side is already covered by the two stroke quads; only
    /// the outer side needs a join triangle. Drawing both sides is what made
    /// the old implementation produce radial spikes inside the donut.
    private func drawStrokeJoin(
        _ stroke: StrokeStyle,
        previous: Point2D,
        point: Point2D,
        next: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        // Joins must be constructed in the same space as the stroke quads.
        // Computing normals in path space and transforming the resulting
        // corner later produces gaps under rotation/non-uniform mirror.
        let previousWorld = transformedPoint(previous, through: transformChain)
        let pointWorld = transformedPoint(point, through: transformChain)
        let nextWorld = transformedPoint(next, through: transformChain)
        let incoming = SIMD2<Double>(pointWorld.x - previousWorld.x, pointWorld.y - previousWorld.y)
        let outgoing = SIMD2<Double>(nextWorld.x - pointWorld.x, nextWorld.y - pointWorld.y)
        let incomingLength = max(simd_length(incoming), 0.000001)
        let outgoingLength = max(simd_length(outgoing), 0.000001)
        let inDirection = incoming / incomingLength
        let outDirection = outgoing / outgoingLength
        let halfWidth = max(stroke.width * 0.5, 0.001)

        guard stroke.lineJoin != .round else {
            drawFilledCircle(
                center: point,
                radius: halfWidth,
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            return
        }

        func intersection(
            _ originA: SIMD2<Double>,
            _ directionA: SIMD2<Double>,
            _ originB: SIMD2<Double>,
            _ directionB: SIMD2<Double>
        ) -> SIMD2<Double>? {
            let cross = directionA.x * directionB.y - directionA.y * directionB.x
            guard abs(cross) > 0.000001 else { return nil }
            let delta = originB - originA
            let t = (delta.x * directionB.y - delta.y * directionB.x) / cross
            return originA + directionA * t
        }

        let inNormal = SIMD2<Double>(-inDirection.y, inDirection.x)
        let outNormal = SIMD2<Double>(-outDirection.y, outDirection.x)
        let pointVector = SIMD2<Double>(pointWorld.x, pointWorld.y)
        let inLeft = pointVector + inNormal * halfWidth
        let outLeft = pointVector + outNormal * halfWidth
        let inRight = pointVector - inNormal * halfWidth
        let outRight = pointVector - outNormal * halfWidth

        let turn = inDirection.x * outDirection.y - inDirection.y * outDirection.x
        // The turn is already measured after the complete transform, so it
        // naturally includes any mirror handedness.
        let outerIsRight = turn > 0
        let outerIncoming = outerIsRight ? inRight : inLeft
        let outerOutgoing = outerIsRight ? outRight : outLeft
        let outerMiter = outerIsRight
            ? intersection(inRight, inDirection, outRight, outDirection)
            : intersection(inLeft, inDirection, outLeft, outDirection)
        let worldPoints: [SIMD2<Float>]

        switch stroke.lineJoin {
        case .bevel:
            worldPoints = [outerIncoming, pointVector, outerOutgoing].map {
                return SIMD2<Float>(Float($0.x), Float($0.y))
            }
        case .miter:
            let resolvedMiter = outerMiter ?? pointVector
            let miterLength = simd_length(resolvedMiter - pointVector)
            // Sketch's miter limit is measured in half-stroke-width units.
            // At an acute angle beyond that limit, Core Graphics/Sketch uses
            // the bevel fallback instead of allowing an unbounded spike.
            let miterPoint = miterLength <= max(stroke.miterLimit, 0) * halfWidth
                ? resolvedMiter
                : pointVector
            worldPoints = [outerIncoming, miterPoint, outerOutgoing].map {
                return SIMD2<Float>(Float($0.x), Float($0.y))
            }
        case .round:
            return
        }

        drawVertices(
            worldPoints.map { Vertex(position: $0, color: color, coordinateSpace: 0) },
            primitive: .triangle,
            in: encoder,
            blendMode: blendMode
        )

        // The two segment quads already cover the inner side of a join, but
        // their rasterized edges can leave a one-pixel seam at a tessellation
        // point. Close that seam with the opposite, interior wedge as well;
        // it lies inside the existing stroke and therefore does not alter
        // the serialized miter/bevel silhouette.
        let innerIncoming = outerIsRight ? inLeft : inRight
        let innerOutgoing = outerIsRight ? outLeft : outRight
        drawVertices(
            [innerIncoming, pointVector, innerOutgoing].map {
                Vertex(position: SIMD2<Float>(Float($0.x), Float($0.y)), color: color, coordinateSpace: 0)
            },
            primitive: .triangle,
            in: encoder,
            blendMode: blendMode
        )
    }

    private func positionedStrokeMesh(for stroke: StrokeStyle, mesh: GeometryMesh) -> GeometryMesh {
        guard mesh.isClosed, stroke.position != .center, let meshBounds = bounds(for: mesh) else {
            return mesh
        }

        let normalizedBounds = meshBounds.normalized
        let halfWidth = max(stroke.width, 0) * 0.5
        let expansion = stroke.position == .inside ? -halfWidth : halfWidth
        let targetWidth = normalizedBounds.size.width + expansion * 2
        let targetHeight = normalizedBounds.size.height + expansion * 2
        guard targetWidth > 0, targetHeight > 0, normalizedBounds.size.width > 0, normalizedBounds.size.height > 0 else {
            return mesh
        }

        let sourceCenter = normalizedBounds.center
        let sourceHalfWidth = normalizedBounds.size.width * 0.5
        let sourceHalfHeight = normalizedBounds.size.height * 0.5
        let targetHalfWidth = targetWidth * 0.5
        let targetHalfHeight = targetHeight * 0.5

        func adjusted(_ point: Point2D) -> Point2D {
            let relativeX = (point.x - sourceCenter.x) / sourceHalfWidth
            let relativeY = (point.y - sourceCenter.y) / sourceHalfHeight
            return Point2D(
                x: sourceCenter.x + relativeX * targetHalfWidth,
                y: sourceCenter.y + relativeY * targetHalfHeight
            )
        }

        return GeometryMesh(
            contours: mesh.contours.map { $0.map(adjusted) },
            triangles: mesh.triangles.map { triangle in
                GeometryTriangle(
                    a: adjusted(triangle.a),
                    b: adjusted(triangle.b),
                    c: adjusted(triangle.c)
                )
            },
            isClosed: mesh.isClosed
        )
    }

    private func expandedMesh(_ mesh: GeometryMesh, by expansion: Double) -> GeometryMesh {
        guard mesh.isClosed, expansion != 0, let meshBounds = bounds(for: mesh) else {
            return mesh
        }

        let normalizedBounds = meshBounds.normalized
        let targetWidth = normalizedBounds.size.width + expansion * 2
        let targetHeight = normalizedBounds.size.height + expansion * 2
        guard targetWidth > 0, targetHeight > 0, normalizedBounds.size.width > 0, normalizedBounds.size.height > 0 else {
            return mesh
        }

        let sourceCenter = normalizedBounds.center
        let sourceHalfWidth = normalizedBounds.size.width * 0.5
        let sourceHalfHeight = normalizedBounds.size.height * 0.5
        let targetHalfWidth = targetWidth * 0.5
        let targetHalfHeight = targetHeight * 0.5

        func adjusted(_ point: Point2D) -> Point2D {
            let relativeX = (point.x - sourceCenter.x) / sourceHalfWidth
            let relativeY = (point.y - sourceCenter.y) / sourceHalfHeight
            return Point2D(
                x: sourceCenter.x + relativeX * targetHalfWidth,
                y: sourceCenter.y + relativeY * targetHalfHeight
            )
        }

        return GeometryMesh(
            contours: mesh.contours.map { $0.map(adjusted) },
            triangles: mesh.triangles.map { triangle in
                GeometryTriangle(
                    a: adjusted(triangle.a),
                    b: adjusted(triangle.b),
                    c: adjusted(triangle.c)
                )
            },
            isClosed: mesh.isClosed
        )
    }

    private func blurSamples(radius: Double) -> [BlurSample] {
        let radius = max(radius, 0)
        guard radius > 0.5 else {
            return [BlurSample(offset: Point2D(x: 0, y: 0), weight: 1)]
        }

        let r = max(radius * 0.35, 0.75)
        let diagonal = r * 0.70710678118
        let offsets = [
            Point2D(x: 0, y: 0),
            Point2D(x: r, y: 0),
            Point2D(x: -r, y: 0),
            Point2D(x: 0, y: r),
            Point2D(x: 0, y: -r),
            Point2D(x: diagonal, y: diagonal),
            Point2D(x: -diagonal, y: diagonal),
            Point2D(x: diagonal, y: -diagonal),
            Point2D(x: -diagonal, y: -diagonal)
        ]
        let centerWeight = 0.22
        let outerWeight = (1 - centerWeight) / Double(offsets.count - 1)
        return offsets.enumerated().map { index, offset in
            BlurSample(offset: offset, weight: index == 0 ? centerWeight : outerWeight)
        }
    }

    private func drawStrokeSegment(
        _ stroke: StrokeStyle,
        from start: Point2D,
        to end: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let dashLength = max(stroke.dashLength, 0)
        guard dashLength > 0 else {
            let segment = cappedSegment(for: stroke, from: start, to: end)
            drawThickSegment(from: segment.start, to: segment.end, blendMode: blendMode, transformChain: transformChain, width: stroke.width, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            drawStrokeCaps(stroke, from: start, to: end, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            return
        }

        let gapLength = max(stroke.gapMatchesDash ? dashLength : stroke.gapLength, 0.1)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let segmentLength = max(sqrt(dx * dx + dy * dy), 0.001)
        let ux = dx / segmentLength
        let uy = dy / segmentLength
        var cursor: Double = 0
        while cursor < segmentLength {
            let dashEnd = min(cursor + dashLength, segmentLength)
            let dashStartPoint = Point2D(x: start.x + ux * cursor, y: start.y + uy * cursor)
            let dashEndPoint = Point2D(x: start.x + ux * dashEnd, y: start.y + uy * dashEnd)
            let segment = cappedSegment(for: stroke, from: dashStartPoint, to: dashEndPoint)
            drawThickSegment(from: segment.start, to: segment.end, blendMode: blendMode, transformChain: transformChain, width: stroke.width, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            drawStrokeCaps(stroke, from: dashStartPoint, to: dashEndPoint, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            cursor = dashEnd + gapLength
        }
    }

    private func cappedSegment(for stroke: StrokeStyle, from start: Point2D, to end: Point2D) -> (start: Point2D, end: Point2D) {
        guard stroke.lineCap == .square else {
            return (start, end)
        }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(sqrt(dx * dx + dy * dy), 0.001)
        let extensionLength = max(stroke.width, 0) * 0.5
        let ux = dx / length
        let uy = dy / length
        return (
            Point2D(x: start.x - ux * extensionLength, y: start.y - uy * extensionLength),
            Point2D(x: end.x + ux * extensionLength, y: end.y + uy * extensionLength)
        )
    }

    private func drawOpenPolylineCaps(
        _ stroke: StrokeStyle,
        points: [Point2D],
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return }
        switch stroke.lineCap {
        case .butt:
            return
        case .round:
            drawStrokeCaps(
                stroke,
                from: first,
                to: last,
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .square:
            let halfWidth = max(stroke.width, 0) * 0.5
            func capExtension(from endpoint: Point2D, toward neighbor: Point2D) -> Point2D {
                let dx = endpoint.x - neighbor.x
                let dy = endpoint.y - neighbor.y
                let length = max(hypot(dx, dy), 0.0001)
                return Point2D(x: endpoint.x + dx / length * halfWidth, y: endpoint.y + dy / length * halfWidth)
            }
            drawThickSegment(
                from: capExtension(from: first, toward: points[1]),
                to: first,
                blendMode: blendMode,
                transformChain: transformChain,
                width: stroke.width,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            drawThickSegment(
                from: last,
                to: capExtension(from: last, toward: points[points.count - 2]),
                blendMode: blendMode,
                transformChain: transformChain,
                width: stroke.width,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawPolylineStrokeJoins(
        _ stroke: StrokeStyle,
        points: [Point2D],
        closed: Bool,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard points.count >= 3 else { return }
        if closed {
            for index in points.indices {
                drawStrokeJoin(
                    stroke,
                    previous: points[(index + points.count - 1) % points.count],
                    point: points[index],
                    next: points[(index + 1) % points.count],
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        } else {
            for index in 1..<(points.count - 1) {
                drawStrokeJoin(
                    stroke,
                    previous: points[index - 1],
                    point: points[index],
                    next: points[index + 1],
                    blendMode: blendMode,
                    transformChain: transformChain,
                    color: color,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                )
            }
        }
    }

    private func drawStrokeCaps(
        _ stroke: StrokeStyle,
        from start: Point2D,
        to end: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard stroke.lineCap == .round else { return }
        let radius = max(stroke.width, 0) * 0.5
        drawFilledCircle(center: start, radius: radius, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
        drawFilledCircle(center: end, radius: radius, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
    }

    private func drawStrokeJoins(
        _ stroke: StrokeStyle,
        points: [Point2D],
        closed: Bool,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard stroke.lineJoin == .round, points.count >= 2 else { return }
        let radius = max(stroke.width, 0) * 0.5
        let joinPoints = closed ? points : Array(points.dropFirst().dropLast())
        for point in joinPoints {
            drawFilledCircle(center: point, radius: radius, blendMode: blendMode, transformChain: transformChain, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
        }
    }

    private func drawPolylineStrokeStrip(
        _ stroke: StrokeStyle,
        points: [Point2D],
        closed: Bool,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        colorAt: ((Point2D) -> SIMD4<Float>)? = nil,
        in encoder: MTLRenderCommandEncoder
    ) {
        guard points.count >= 2 else { return }
        let world = points.map { transformedPoint($0, through: transformChain) }
        let halfWidth = max(Float(stroke.width) * 0.5, 0.001)

        func normal(from a: Point2D, to b: Point2D) -> SIMD2<Float> {
            let direction = SIMD2<Float>(Float(b.x - a.x), Float(b.y - a.y))
            let length = max(simd_length(direction), 0.001)
            return SIMD2<Float>(-direction.y / length, direction.x / length)
        }

        var vertices: [Vertex] = []
        let count = world.count
        let stripCount = closed ? count + 1 : count
        vertices.reserveCapacity(stripCount * 2)
        for index in 0..<stripCount {
            let sourceIndex = index % count
            let point = world[sourceIndex]
            let previousIndex = sourceIndex == 0 ? (closed ? count - 1 : 0) : sourceIndex - 1
            let nextIndex = sourceIndex == count - 1 ? (closed ? 0 : count - 1) : sourceIndex + 1
            let previousNormal = normal(from: world[previousIndex], to: point)
            let nextNormal = normal(from: point, to: world[nextIndex])
            let offset: SIMD2<Float>
            if !closed && sourceIndex == 0 {
                offset = nextNormal * halfWidth
            } else if !closed && sourceIndex == count - 1 {
                offset = previousNormal * halfWidth
            } else {
                let bisector = previousNormal + nextNormal
                let bisectorLength = simd_length(bisector)
                if bisectorLength < 0.0001 {
                    offset = nextNormal * halfWidth
                } else {
                    let miter = bisector / bisectorLength
                    let denominator = simd_dot(miter, nextNormal)
                    let miterLength = abs(denominator) > 0.0001
                        ? min(halfWidth / abs(denominator), halfWidth * 8)
                        : halfWidth
                    offset = miter * Float(miterLength)
                }
            }
            let position = SIMD2<Float>(Float(point.x), Float(point.y))
            let vertexColor = colorAt?(points[sourceIndex]) ?? color
            vertices.append(Vertex(position: position + offset, color: vertexColor, coordinateSpace: 0))
            vertices.append(Vertex(position: position - offset, color: vertexColor, coordinateSpace: 0))
        }
        drawVertices(vertices, primitive: .triangleStrip, in: encoder, blendMode: blendMode)
    }

    private func drawThickSegment(
        from start: Point2D,
        to end: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        width: Double,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let startWorld = transformedPoint(start, through: transformChain)
        let endWorld = transformedPoint(end, through: transformChain)
        let direction = SIMD2<Float>(
            Float(endWorld.x - startWorld.x),
            Float(endWorld.y - startWorld.y)
        )
        let length = max(simd_length(direction), 0.001)
        let normal = SIMD2<Float>(-direction.y / length, direction.x / length)
        // Preserve Sketch's serialized sub-pixel stroke width. Coverage for
        // hairlines must be improved by the rasterizer, not by changing the
        // document geometry.
        let halfWidth = max(Float(width) * 0.5, 0.001)
        let offset = normal * halfWidth
        let startPosition = SIMD2<Float>(Float(startWorld.x), Float(startWorld.y))
        let endPosition = SIMD2<Float>(Float(endWorld.x), Float(endWorld.y))
        drawVertices(
            [
                Vertex(position: startPosition + offset, color: color, coordinateSpace: 0),
                Vertex(position: startPosition - offset, color: color, coordinateSpace: 0),
                Vertex(position: endPosition + offset, color: color, coordinateSpace: 0),
                Vertex(position: endPosition - offset, color: color, coordinateSpace: 0)
            ],
            primitive: .triangleStrip,
            in: encoder,
            blendMode: blendMode
        )
    }

    private func drawGradientThickSegment(
        from start: Point2D,
        to end: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        width: Double,
        startColor: SIMD4<Float>,
        endColor: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let startWorld = transformedPoint(start, through: transformChain)
        let endWorld = transformedPoint(end, through: transformChain)
        let direction = SIMD2<Float>(
            Float(endWorld.x - startWorld.x),
            Float(endWorld.y - startWorld.y)
        )
        let length = max(simd_length(direction), 0.001)
        let normal = SIMD2<Float>(-direction.y / length, direction.x / length)
        let offset = normal * max(Float(width) * 0.5, 0.001)
        let startPosition = SIMD2<Float>(Float(startWorld.x), Float(startWorld.y))
        let endPosition = SIMD2<Float>(Float(endWorld.x), Float(endWorld.y))
        drawVertices(
            [
                Vertex(position: startPosition + offset, color: startColor, coordinateSpace: 0),
                Vertex(position: startPosition - offset, color: startColor, coordinateSpace: 0),
                Vertex(position: endPosition + offset, color: endColor, coordinateSpace: 0),
                Vertex(position: endPosition - offset, color: endColor, coordinateSpace: 0)
            ],
            primitive: .triangleStrip,
            in: encoder,
            blendMode: blendMode
        )
    }

    private func drawArrowheads(
        _ stroke: StrokeStyle,
        points: [Point2D],
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard points.count >= 2 else { return }
        if stroke.startArrowhead != .none {
            drawArrowhead(
                style: stroke.startArrowhead,
                tip: points[0],
                tail: points[1],
                blendMode: blendMode,
                transformChain: transformChain,
                strokeWidth: stroke.width,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
        if stroke.endArrowhead != .none {
            drawArrowhead(
                style: stroke.endArrowhead,
                tip: points[points.count - 1],
                tail: points[points.count - 2],
                blendMode: blendMode,
                transformChain: transformChain,
                strokeWidth: stroke.width,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        }
    }

    private func drawArrowhead(
        style: StrokeStyle.StrokeArrowheadStyle,
        tip: Point2D,
        tail: Point2D,
        blendMode: String,
        transformChain: [RenderNode],
        strokeWidth: Double,
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard style != .none else { return }
        let dx = tip.x - tail.x
        let dy = tip.y - tail.y
        let length = max(sqrt(dx * dx + dy * dy), 0.001)
        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux
        let headLength = max(10, strokeWidth * 4)
        let halfWidth = max(5, strokeWidth * 2.2)

        let base = Point2D(x: tip.x - ux * headLength, y: tip.y - uy * headLength)
        let left = Point2D(x: base.x + px * halfWidth, y: base.y + py * halfWidth)
        let right = Point2D(x: base.x - px * halfWidth, y: base.y - py * halfWidth)

        switch style {
        case .openArrow, .line:
            drawThickSegment(from: tip, to: left, blendMode: blendMode, transformChain: transformChain, width: strokeWidth, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
            drawThickSegment(from: tip, to: right, blendMode: blendMode, transformChain: transformChain, width: strokeWidth, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
        case .filledArrow:
            drawVertices(
                [
                    vertex(from: tip, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale),
                    vertex(from: left, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale),
                    vertex(from: right, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale)
                ],
                primitive: .triangle,
                in: encoder,
                blendMode: blendMode
            )
        case .openCircle:
            drawStrokedCircle(
                center: tip,
                radius: halfWidth,
                strokeWidth: max(strokeWidth, 1),
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .filledCircle:
            drawFilledCircle(
                center: tip,
                radius: halfWidth,
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .openSquare:
            drawStrokedRect(
                Rect2D(
                    origin: Point2D(x: tip.x - halfWidth, y: tip.y - halfWidth),
                    size: Size2D(width: halfWidth * 2, height: halfWidth * 2)
                ),
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .filledSquare:
            drawFilledRect(
                Rect2D(
                    origin: Point2D(x: tip.x - halfWidth, y: tip.y - halfWidth),
                    size: Size2D(width: halfWidth * 2, height: halfWidth * 2)
                ),
                blendMode: blendMode,
                transformChain: transformChain,
                color: color,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
        case .none:
            break
        }
    }

    private enum ClipStencilMode {
        case increment
        case decrement
        case evenOddToggle
    }

    private func clipMesh(for node: RenderNode) -> GeometryMesh? {
        let mesh = geometryCache.mesh(for: node)
        return mesh.isEmpty ? nil : mesh
    }

    private func drawMaskGeometryToStencil(
        for node: RenderNode,
        ancestry: [RenderNode],
        stencilDepth: Int,
        mode: ClipStencilMode,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> Bool {
        guard node.visibility else { return false }
        let transformChain = ancestry + [node]
        var drewGeometry = false

        // A ShapeGroup mask already owns one resolved mesh for all of its
        // serialized operands. Writing that mesh and then its child paths
        // again changes Sketch's Add/even-odd result: the inner contour of a
        // donut is written a second time and the hole is filled in stencil.
        // Symbol-instance masks are different; their instance frame is only
        // a container and the actual mask geometry lives in expanded master
        // children.
        let isAggregateShapeGroup: Bool = {
            guard !node.children.isEmpty else { return false }
            if case .group(let group) = node.nodePayload {
                return group.isSketchShapeGroup
            }
            return false
        }()
        let shouldDrawOwnMesh: Bool
        switch node.nodePayload {
        case .symbolInstance:
            shouldDrawOwnMesh = false
        default:
            // ShapeGroups own the resolved compound mesh. Regular containers
            // may still need their own frame geometry before recursing.
            shouldDrawOwnMesh = true
        }
        if shouldDrawOwnMesh, let mesh = clipMesh(for: node) {
            drawMeshToStencil(
                mesh,
                transformChain: transformChain,
                stencilDepth: stencilDepth,
                mode: mode,
                in: encoder,
                viewport: viewport,
                pixelScale: pixelScale
            )
            drewGeometry = true
        }

        // Recurse for containers and symbol instances. A ShapeGroup recurses
        // only when its aggregate mesh was empty, so a valid Boolean/winding
        // result is written exactly once to the stencil.
        if !isAggregateShapeGroup {
            for child in node.children where child.visibility {
                drewGeometry = drawMaskGeometryToStencil(
                    for: child,
                    ancestry: transformChain,
                    stencilDepth: stencilDepth,
                    mode: mode,
                    in: encoder,
                    viewport: viewport,
                    pixelScale: pixelScale
                ) || drewGeometry
            }
        }

        return drewGeometry
    }

    private func shouldClipChildren(of node: RenderNode) -> Bool {
        // An Artboard is a clipping container in Sketch by definition. Keep
        // the serialized flag as an additional source of truth for imported
        // frame-like containers, but do not let a missing/legacy flag disable
        // the Artboard boundary and leak children outside its background.
        node.nodePayload.isArtboardContainer
            || node.nodePayload.artboardData?.clipsContent == true
    }

    private func drawMeshToStencil(
        _ mesh: GeometryMesh,
        transformChain: [RenderNode],
        stencilDepth: Int,
        mode: ClipStencilMode,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard !mesh.triangles.isEmpty else { return }
        let vertices = mesh.triangles.flatMap { triangle in
            [
                vertex(from: triangle.a, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.b, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale),
                vertex(from: triangle.c, transformChain: transformChain, color: SIMD4<Float>(1, 1, 1, 1), viewport: viewport, pixelScale: pixelScale)
            ]
        }

        if isCapturingStaticScene {
            flushGeometryBatch(in: encoder)
            cachedDraws.append(.stencil(vertices: vertices, mode: mode, depth: stencilDepth))
            staticCaptureStencilDepth = mode == .increment
                ? stencilDepth + 1
                : max(stencilDepth, 0)
            return
        }

        switch mode {
        case .increment:
            flushGeometryBatch(in: encoder)
            encoder.setDepthStencilState(maskIncrementStencilState)
            encoder.setStencilReferenceValue(UInt32(max(stencilDepth, 0)))
        case .decrement:
            flushGeometryBatch(in: encoder)
            encoder.setDepthStencilState(maskDecrementStencilState)
            // The pixels inside this mask were incremented to the next
            // depth. Match that value when closing the scope.
            encoder.setStencilReferenceValue(UInt32(max(stencilDepth + 1, 0)))
        case .evenOddToggle:
            flushGeometryBatch(in: encoder)
            encoder.setDepthStencilState(evenOddToggleStencilState)
            encoder.setStencilReferenceValue(UInt32(max(stencilDepth, 0)))
        }

        drawVertices(vertices, primitive: .triangle, in: encoder, pipelineState: stencilPipelineState)
    }

    private func drawFilledRect(
        _ rect: Rect2D,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let rect = rect.normalized
        let points = [
            Point2D(x: rect.minX, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.minY),
            Point2D(x: rect.minX, y: rect.maxY),
            Point2D(x: rect.maxX, y: rect.maxY)
        ]
        drawVertices(
            points.map { vertex(from: $0, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale) },
            primitive: .triangleStrip,
            in: encoder,
            blendMode: blendMode
        )
    }

    private func drawFilledCircle(
        center: Point2D,
        radius: Double,
        segments: Int = 28,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard radius > 0 else { return }
        let steps = max(segments, 12)
        var vertices: [Vertex] = []
        vertices.reserveCapacity(steps * 3)
        for index in 0..<steps {
            let a0 = Double(index) / Double(steps) * Double.pi * 2
            let a1 = Double(index + 1) / Double(steps) * Double.pi * 2
            let p0 = Point2D(x: center.x + cos(a0) * radius, y: center.y + sin(a0) * radius)
            let p1 = Point2D(x: center.x + cos(a1) * radius, y: center.y + sin(a1) * radius)
            vertices.append(vertex(from: center, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale))
            vertices.append(vertex(from: p0, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale))
            vertices.append(vertex(from: p1, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale))
        }
        drawVertices(vertices, primitive: .triangle, in: encoder, blendMode: blendMode)
    }

    private func drawStrokedCircle(
        center: Point2D,
        radius: Double,
        strokeWidth: Double,
        segments: Int = 28,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        guard radius > 0 else { return }
        let steps = max(segments, 12)
        for index in 0..<steps {
            let a0 = Double(index) / Double(steps) * Double.pi * 2
            let a1 = Double(index + 1) / Double(steps) * Double.pi * 2
            let p0 = Point2D(x: center.x + cos(a0) * radius, y: center.y + sin(a0) * radius)
            let p1 = Point2D(x: center.x + cos(a1) * radius, y: center.y + sin(a1) * radius)
            drawThickSegment(from: p0, to: p1, blendMode: blendMode, transformChain: transformChain, width: strokeWidth, color: color, in: encoder, viewport: viewport, pixelScale: pixelScale)
        }
    }

    private func drawStrokedRect(
        _ rect: Rect2D,
        blendMode: String,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
        let rect = rect.normalized
        let topLeft = Point2D(x: rect.minX, y: rect.minY)
        let topRight = Point2D(x: rect.maxX, y: rect.minY)
        let bottomRight = Point2D(x: rect.maxX, y: rect.maxY)
        let bottomLeft = Point2D(x: rect.minX, y: rect.maxY)
        let points = [topLeft, topRight, topRight, bottomRight, bottomRight, bottomLeft, bottomLeft, topLeft]
        drawVertices(
            points.map { vertex(from: $0, transformChain: transformChain, color: color, viewport: viewport, pixelScale: pixelScale) },
            primitive: .line,
            in: encoder,
            blendMode: blendMode
        )
    }

    private func vertex(
        from point: Point2D,
        transformChain: [RenderNode],
        color: SIMD4<Float>,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> Vertex {
        if let nodeID = transformChain.last?.id,
           let transform = activeCompiledWorldTransforms?[nodeID] {
            return Vertex(
                position: SIMD2<Float>(Float(point.x), Float(point.y)),
                color: color,
                coordinateSpace: 0,
                transformRow0: SIMD2<Float>(Float(transform.a), Float(transform.c)),
                transformRow1: SIMD2<Float>(Float(transform.b), Float(transform.d)),
                transformTranslation: SIMD2<Float>(Float(transform.tx), Float(transform.ty))
            )
        }
        let worldPoint = transformedPoint(point, through: transformChain)
        return Vertex(
            position: SIMD2<Float>(
                Float(worldPoint.x),
                Float(worldPoint.y)
            ),
            color: color,
            coordinateSpace: 0
        )
    }

    private func drawVertices(
        _ vertices: [Vertex],
        primitive: MTLPrimitiveType,
        in encoder: MTLRenderCommandEncoder
    ) {
        drawVertices(vertices, primitive: primitive, in: encoder, blendMode: "normal")
    }

    private func drawVertices(
        _ vertices: [Vertex],
        primitive: MTLPrimitiveType,
        in encoder: MTLRenderCommandEncoder,
        blendMode: String
    ) {
        drawVertices(vertices, primitive: primitive, in: encoder, pipelineState: pipelineState(for: blendMode, textured: false))
    }

    private func drawVertices(
        _ vertices: [Vertex],
        primitive: MTLPrimitiveType,
        in encoder: MTLRenderCommandEncoder,
        pipelineState: MTLRenderPipelineState
    ) {
        guard !vertices.isEmpty else { return }
        perfVertices += vertices.count
        perfDrawCalls += 1
#if DEBUG
#endif
        if primitive == .triangleStrip {
            flushGeometryBatch(in: encoder)
            pendingGeometryPrimitive = primitive
            pendingGeometryPipeline = pipelineState
            pendingGeometryVertices = vertices
            flushGeometryBatch(in: encoder)
            return
        }
        if pendingGeometryPrimitive != primitive || pendingGeometryPipeline !== pipelineState {
            flushGeometryBatch(in: encoder)
            pendingGeometryPrimitive = primitive
            pendingGeometryPipeline = pipelineState
        }
        pendingGeometryVertices.append(contentsOf: vertices)
    }

    private func drawTexture(
        _ texture: MTLTexture,
        in rect: Rect2D,
        opacity: Double,
        flippedHorizontally: Bool,
        flippedVertically: Bool,
        adjustments: ImageAdjustments?,
        tintColor: SIMD4<Float>? = nil,
        alphaMask: Bool = false,
        premultipliedAlpha: Bool = false,
        textureCoordinates: Rect2D? = nil,
        blendMode: String = "normal",
        transformChain: [RenderNode],
        backdropEffect: EffectStyle? = nil,
        backdropSourceBounds: Rect2D? = nil,
        backdropFills: [BackdropFill] = [],
        backdropFillTextures: [MTLTexture?] = [],
        in encoder: MTLRenderCommandEncoder,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) {
#if DEBUG
#endif
        let rect = rect.normalized
        let localTopLeft = Point2D(x: rect.minX, y: rect.minY)
        let localTopRight = Point2D(x: rect.maxX, y: rect.minY)
        let localBottomLeft = Point2D(x: rect.minX, y: rect.maxY)
        let localBottomRight = Point2D(x: rect.maxX, y: rect.maxY)
        let transform = transformChain.last.flatMap { activeCompiledWorldTransforms?[$0.id] }
        let points = transform == nil
            ? [
                transformedPoint(localTopLeft, through: transformChain),
                transformedPoint(localTopRight, through: transformChain),
                transformedPoint(localBottomLeft, through: transformChain),
                transformedPoint(localBottomRight, through: transformChain)
            ]
            : [localTopLeft, localTopRight, localBottomLeft, localBottomRight]
        let fillPoints = [localTopLeft, localTopRight, localBottomLeft, localBottomRight]
            .map { transformedPoint($0, through: transformChain) }
        let fillMinX = fillPoints.map(\.x).min() ?? rect.minX
        let fillMaxX = fillPoints.map(\.x).max() ?? rect.maxX
        let fillMinY = fillPoints.map(\.y).min() ?? rect.minY
        let fillMaxY = fillPoints.map(\.y).max() ?? rect.maxY
        let fillBounds = Rect2D(
            origin: Point2D(x: fillMinX, y: fillMinY),
            size: Size2D(width: max(fillMaxX - fillMinX, 0.0001), height: max(fillMaxY - fillMinY, 0.0001))
        )
        let topLeft = SIMD2<Float>(Float(points[0].x), Float(points[0].y))
        let topRight = SIMD2<Float>(Float(points[1].x), Float(points[1].y))
        let bottomLeft = SIMD2<Float>(Float(points[2].x), Float(points[2].y))
        let bottomRight = SIMD2<Float>(Float(points[3].x), Float(points[3].y))

        let sourceRect = textureCoordinates?.normalized ?? Rect2D(
            origin: Point2D(x: 0, y: 0),
            size: Size2D(width: 1, height: 1)
        )
        var u0 = Float(sourceRect.minX)
        var u1 = Float(sourceRect.maxX)
        var v0 = Float(sourceRect.minY)
        var v1 = Float(sourceRect.maxY)
        if flippedHorizontally {
            swap(&u0, &u1)
        }
        if flippedVertically {
            swap(&v0, &v1)
        }

        let tint = tintColor ?? SIMD4<Float>(1, 1, 1, Float(clamp01(opacity)))
        let row0 = transform.map { SIMD2<Float>(Float($0.a), Float($0.c)) } ?? SIMD2<Float>(1, 0)
        let row1 = transform.map { SIMD2<Float>(Float($0.b), Float($0.d)) } ?? SIMD2<Float>(0, 1)
        let translation = transform.map { SIMD2<Float>(Float($0.tx), Float($0.ty)) } ?? .zero
        let vertices = [
            TextureVertex(position: topLeft, texCoord: SIMD2<Float>(u0, v0), tint: tint, coordinateSpace: 0, transformRow0: row0, transformRow1: row1, transformTranslation: translation),
            TextureVertex(position: topRight, texCoord: SIMD2<Float>(u1, v0), tint: tint, coordinateSpace: 0, transformRow0: row0, transformRow1: row1, transformTranslation: translation),
            TextureVertex(position: bottomLeft, texCoord: SIMD2<Float>(u0, v1), tint: tint, coordinateSpace: 0, transformRow0: row0, transformRow1: row1, transformTranslation: translation),
            TextureVertex(position: bottomRight, texCoord: SIMD2<Float>(u1, v1), tint: tint, coordinateSpace: 0, transformRow0: row0, transformRow1: row1, transformTranslation: translation)
        ]

        let texturePipeline = pipelineState(for: blendMode, textured: true)
        var textureUniforms: TextureUniforms
        if let backdropEffect, let backdropSourceBounds {
            textureUniforms = TextureUniforms(
                backdrop: backdropEffect,
                sourceBounds: backdropSourceBounds,
                fillBounds: fillBounds,
                opacity: opacity,
                fillCount: backdropFills.count,
                fills: backdropFills
            )
        } else {
            textureUniforms = TextureUniforms(
                adjustments: adjustments,
                alphaMask: alphaMask,
                premultipliedAlpha: premultipliedAlpha
            )
        }
        if isCapturingStaticScene {
            flushGeometryBatch(in: encoder)
            cachedDraws.append(.texture(CachedTextureDraw(
                vertices: vertices,
                pipeline: texturePipeline,
                // For backdrop draws this is only a placeholder during cache
                // construction. The current command buffer's blurred
                // texture is rebound immediately before ICB execution.
                texture: texture,
                uniforms: textureUniforms,
                backdropFills: backdropFills,
                backdropFillTextures: backdropFillTextures,
                stencilDepth: staticCaptureStencilDepth,
                usesEvenOddStencil: staticCaptureUsesEvenOddStencil
            )))
            return
        }
        flushGeometryBatch(in: encoder)
        if activePipelineState !== texturePipeline {
            encoder.setRenderPipelineState(texturePipeline)
            activePipelineState = texturePipeline
        }
        let length = MemoryLayout<TextureVertex>.stride * vertices.count
        guard let allocation = allocateFrameVertexBytes(vertices, length: length) else { return }
        encoder.setVertexBuffer(allocation.buffer, offset: allocation.offset, index: 0)
        guard let uniformAllocation = allocateFrameBytes(
            [textureUniforms],
            length: MemoryLayout<TextureUniforms>.stride
        ), let argumentAllocation = allocateFrameBytes(
            [UInt8](repeating: 0, count: textureArgumentEncoder.encodedLength),
            length: textureArgumentEncoder.encodedLength,
            alignment: 256
        ) else { return }
        textureArgumentEncoder.setArgumentBuffer(
            argumentAllocation.buffer,
            offset: argumentAllocation.offset
        )
        // Backdrop effects sample the destination produced by the GPU blur
        // passes. The node's source texture is only the input/placeholder for
        // ordinary textured nodes; binding it here makes the glass look like
        // an unprocessed frame or screenshot.
        let boundTexture = texture
        textureArgumentEncoder.setTexture(boundTexture, index: 0)
        textureArgumentEncoder.setSamplerState(samplerState, index: 1)
        textureArgumentEncoder.setSamplerState(patternSamplerState, index: 6)
        textureArgumentEncoder.setBuffer(
            uniformAllocation.buffer,
            offset: uniformAllocation.offset,
            index: 2
        )
        let backdropFillBuffer: MTLBuffer?
        if backdropFills.isEmpty {
            backdropFillBuffer = nil
        } else {
            backdropFillBuffer = allocateFrameBytes(
                backdropFills,
                length: MemoryLayout<BackdropFill>.stride * backdropFills.count
            ).map { allocation in
                textureArgumentEncoder.setBuffer(
                    allocation.buffer,
                    offset: allocation.offset,
                    index: 3
                )
                return allocation.buffer
            }
        }
        if backdropFillBuffer == nil {
            textureArgumentEncoder.setBuffer(nil, offset: 0, index: 3)
        }
        if backdropFillTextures.indices.contains(0), let fillTexture = backdropFillTextures[0] {
            textureArgumentEncoder.setTexture(fillTexture, index: 4)
            encoder.useResource(fillTexture, usage: .read, stages: .fragment)
        }
        if backdropFillTextures.indices.contains(1), let fillTexture = backdropFillTextures[1] {
            textureArgumentEncoder.setTexture(fillTexture, index: 5)
            encoder.useResource(fillTexture, usage: .read, stages: .fragment)
        }
        encoder.setFragmentBuffer(
            argumentAllocation.buffer,
            offset: argumentAllocation.offset,
            index: 0
        )
        // The texture fragment shader reads the frame-space backdrop mapping
        // from this stable per-frame uniform. It is not a per-node update.
        var frameUniforms = activeFrameUniforms
        encoder.setFragmentBytes(
            &frameUniforms,
            length: MemoryLayout<Uniforms>.stride,
            index: 1
        )
        encoder.useResource(boundTexture, usage: .read, stages: .fragment)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices.count)
    }

    #if false
    private func captureDynamicBackdropTexture(
        for node: RenderNode,
        transformChain: [RenderNode],
        slot: Int,
        clipDepth: Int,
        in encoder: MTLRenderCommandEncoder
    ) {
        let rect = node.bounds.normalized
        let localPoints = [
            Point2D(x: rect.minX, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.minY),
            Point2D(x: rect.minX, y: rect.maxY),
            Point2D(x: rect.maxX, y: rect.maxY)
        ]
        let transform = transformChain.last.flatMap { activeCompiledWorldTransforms?[$0.id] }
        let points = transform == nil
            ? localPoints.map { transformedPoint($0, through: transformChain) }
            : localPoints
        let row0 = transform.map { SIMD2<Float>(Float($0.a), Float($0.c)) } ?? SIMD2<Float>(1, 0)
        let row1 = transform.map { SIMD2<Float>(Float($0.b), Float($0.d)) } ?? SIMD2<Float>(0, 1)
        let translation = transform.map { SIMD2<Float>(Float($0.tx), Float($0.ty)) } ?? .zero
        // The backdrop uniform owns node opacity; keeping tint opaque avoids
        // applying the same opacity twice in the shader.
        let tint = SIMD4<Float>(1, 1, 1, 1)
        let backdropEffect = node.effects.first(where: { $0.enabled && $0.kind.isBackdropEffect })
        let backdropFills = backdropFillData(for: node)
        let backdropUniforms: TextureUniforms
        if let backdropEffect, let sourceBounds = compiledBackdropSourceBounds {
            backdropUniforms = TextureUniforms(
                backdrop: backdropEffect,
                sourceBounds: sourceBounds,
                fillBounds: sourceBounds,
                opacity: effectiveOpacity(for: node),
                fillCount: backdropFills.count,
                fills: backdropFills
            )
        } else {
            backdropUniforms = TextureUniforms(adjustments: nil, alphaMask: false)
        }
        let vertices = points.enumerated().map { index, point in
            TextureVertex(
                position: SIMD2<Float>(Float(point.x), Float(point.y)),
                texCoord: SIMD2<Float>(index == 1 || index == 3 ? 1 : 0, index >= 2 ? 1 : 0),
                tint: tint,
                coordinateSpace: 0,
                transformRow0: row0,
                transformRow1: row1,
                transformTranslation: translation
            )
        }
        let backdropMesh = containerMesh(for: node)
        if !backdropMesh.triangles.isEmpty {
            drawMeshToStencil(
                backdropMesh,
                transformChain: transformChain,
                stencilDepth: clipDepth,
                mode: .increment,
                in: encoder,
                viewport: CanvasViewport(),
                pixelScale: SIMD2<Float>(1, 1)
            )
        }
        flushGeometryBatch(in: encoder)
        capturedDraws.append(
            .dynamicTexture(
                CapturedTextureDraw(
                    vertices: vertices,
                    pipeline: pipelineState(for: "normal", textured: true),
                    texture: nil,
                    uniforms: backdropUniforms,
                    backdropFills: backdropFills
                ),
                slot: slot,
                depth: clipDepth + 1
            )
        )
        if !backdropMesh.triangles.isEmpty {
            drawMeshToStencil(
                backdropMesh,
                transformChain: transformChain,
                stencilDepth: clipDepth + 1,
                mode: .decrement,
                in: encoder,
                viewport: CanvasViewport(),
                pixelScale: SIMD2<Float>(1, 1)
            )
        }
    }

    #endif

    /// Backdrop filters compose the source document's fills against the
    /// filtered destination, in document order. Sketch's Glass styles use
    /// linear gradient fills for the material body, so preserve their stops
    /// instead of reducing them to the fill's fallback color.
    private func backdropFillData(for node: RenderNode) -> [BackdropFill] {
        backdropFillResources(for: node).fills
    }

    private func backdropFillResources(for node: RenderNode) -> (fills: [BackdropFill], textures: [MTLTexture?]) {
        guard node.effects.contains(where: { $0.enabled && $0.kind.isBackdropEffect }) else {
            return ([], [])
        }
        var fills: [BackdropFill] = []
        var textures: [MTLTexture?] = []
        for fill in node.fills {
            guard fill.enabled else { continue }
            let blendMode = backdropBlendModeValue(fill.blendMode)
            switch fill.kind {
            case .solid:
                fills.append(BackdropFill(
                    color: color(from: fill.color, alphaMultiplier: fill.opacity),
                    blendMode: blendMode
                ))
                textures.append(nil)
            case .linearGradient:
                let stops = fill.gradient.stops.sorted { $0.position < $1.position }.prefix(4)
                guard !stops.isEmpty else { continue }
                let stopArray = Array(stops)
                let colors = stopArray.map {
                    color(from: $0.color, alphaMultiplier: fill.opacity * $0.opacity)
                }
                let paddedColors = colors + Array(repeating: colors.last ?? SIMD4<Float>(1, 1, 1, 0), count: 4 - colors.count)
                let positions = stopArray.map { Float(clamp01($0.position)) }
                let paddedPositions = positions + Array(repeating: positions.last ?? 1, count: 4 - positions.count)
                fills.append(BackdropFill(
                    color: paddedColors[0],
                    gradientFrom: SIMD2<Float>(Float(fill.gradient.fromX), Float(fill.gradient.fromY)),
                    gradientTo: SIMD2<Float>(Float(fill.gradient.toX), Float(fill.gradient.toY)),
                    stopPositions: SIMD4<Float>(paddedPositions[0], paddedPositions[1], paddedPositions[2], paddedPositions[3]),
                    stopColors: paddedColors,
                    blendMode: blendMode,
                    kind: 1,
                    stopCount: UInt32(stopArray.count)
                ))
                textures.append(nil)
            case .pattern, .image:
                guard let image = fill.pattern.image, image.data != nil else { continue }
                // `patternFillType` and `patternTileScale` are serialized by
                // Sketch. Preserve both through to the GPU rather than
                // choosing a content mode from the rendered appearance.
                let patternFillType = fill.pattern.imagePatternFillType
                    .flatMap(UInt32.init(exactly:)) ?? .max
                let imageCoverage = fill.gradient.stops.isEmpty
                    ? 1.0
                    : fill.gradient.stops.reduce(0.0) { $0 + clamp01($1.opacity) }
                        / Double(fill.gradient.stops.count)
                fills.append(BackdropFill(
                    // Keep the same source-over inputs as an ordinary image
                    // fill: linear tint RGB plus the effective source alpha.
                    color: color(from: fill.color, alphaMultiplier: fill.opacity * imageCoverage),
                    blendMode: blendMode,
                    kind: 2,
                    patternTileScale: Float(fill.pattern.scale),
                    patternFillType: patternFillType
                ))
                let texture = patternTexture(for: image)
                #if DEBUG
                logPatternResourceBinding(
                    node: node,
                    image: image,
                    texture: texture,
                    patternFillType: patternFillType,
                    patternTileScale: Float(fill.pattern.scale)
                )
                #endif
                textures.append(texture)
            case .radialGradient, .angularGradient:
                // These fills have no image semantics. Keep them out of the
                // backdrop image slots rather than silently changing their
                // source kind; their normal Metal fill path remains intact.
                continue
            }
        }
#if DEBUG
        if Self.verboseTraceEnabled {
        let textureStates = textures.enumerated().map { index, texture in
            let state = texture == nil ? "nil" : "metal"
            return "\(index):\(state)"
        }.joined(separator: ",")
        print("[BackdropTrace] material node=\(node.name) fills=\(fills.count) textures=[\(textureStates)]")
        }
#endif
        return (fills, textures)
    }

    private func backdropBlendModeValue(_ blendMode: String) -> UInt32 {
        switch blendMode.lowercased() {
        case "multiply": return 1
        case "screen": return 2
        case "darken": return 3
        case "lighten": return 4
        case "colorburn": return 5
        case "colordodge": return 6
        case "overlay": return 7
        case "softlight": return 8
        case "hardlight": return 9
        case "difference": return 10
        case "exclusion": return 11
        case "hue": return 12
        case "saturation": return 13
        case "color": return 14
        case "luminosity": return 15
        case "plusdarker": return 16
        case "pluslighter": return 17
        default: return 0
        }
    }

    private func flushGeometryBatch(in encoder: MTLRenderCommandEncoder) {
        guard let primitive = pendingGeometryPrimitive,
              let pipeline = pendingGeometryPipeline,
              !pendingGeometryVertices.isEmpty else {
            pendingGeometryVertices.removeAll(keepingCapacity: true)
            pendingGeometryPrimitive = nil
            pendingGeometryPipeline = nil
            return
        }

        if activePipelineState !== pipeline {
            encoder.setRenderPipelineState(pipeline)
            activePipelineState = pipeline
        }
        let vertices = pendingGeometryVertices
        let length = MemoryLayout<Vertex>.stride * vertices.count
        if isCapturingStaticScene {
            cachedDraws.append(.color(CachedColorDraw(
                vertices: vertices,
                primitive: primitive,
                pipeline: pipeline,
                stencilDepth: staticCaptureStencilDepth,
                usesEvenOddStencil: staticCaptureUsesEvenOddStencil
            )))
            pendingGeometryVertices.removeAll(keepingCapacity: true)
            pendingGeometryPrimitive = nil
            pendingGeometryPipeline = nil
            return
        }
        if let allocation = allocateFrameVertexBytes(vertices, length: length) {
            encoder.setVertexBuffer(allocation.buffer, offset: allocation.offset, index: 0)
            encoder.drawPrimitives(type: primitive, vertexStart: 0, vertexCount: vertices.count)
        }
        pendingGeometryVertices.removeAll(keepingCapacity: true)
        pendingGeometryPrimitive = nil
        pendingGeometryPipeline = nil
    }

    private func beginFrameVertexArena(commandBuffer: MTLCommandBuffer) {
        frameVertexOffset = 0
        pendingGeometryVertices.removeAll(keepingCapacity: true)
        pendingGeometryPrimitive = nil
        pendingGeometryPipeline = nil

        // Reuse arenas after their command buffer completes. If all arenas
        // are still in flight, allocate one without waiting on the GPU.
        let count = frameVertexBuffers.count
        let reusableIndex: Int? = count == 0 ? nil : (1...count).compactMap { step in
            let index = (frameVertexBufferCursor + step) % count
            return frameVertexBufferInUse[index] ? nil : index
        }.first
        let index: Int
        if let reusableIndex {
            index = reusableIndex
        } else {
            guard let buffer = device.makeBuffer(
                length: 8 * 1024 * 1024,
                options: .storageModeShared
            ) else {
                frameVertexBuffer = nil
                return
            }
            frameVertexBuffers.append(buffer)
            frameVertexBufferInUse.append(false)
            index = frameVertexBuffers.count - 1
        }
        frameVertexBufferCursor = index
        frameVertexBuffer = frameVertexBuffers[index]
        frameVertexBufferInUse[index] = true
        commandBuffer.addCompletedHandler { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.frameVertexBufferInUse.indices.contains(index) else { return }
                self.frameVertexBufferInUse[index] = false
            }
        }
    }

    private func allocateFrameVertexBytes<T>(
        _ values: [T],
        length: Int
    ) -> (buffer: MTLBuffer, offset: Int)? {
        allocateFrameBytes(values, length: length)
    }

    private func allocateFrameBytes<T>(
        _ values: [T],
        length: Int,
        alignment: Int = 16
    ) -> (buffer: MTLBuffer, offset: Int)? {
        guard length > 0 else { return nil }
        let safeAlignment = max(alignment, 1)
        var alignedOffset = (frameVertexOffset + safeAlignment - 1) / safeAlignment * safeAlignment
        var requiredLength = alignedOffset + length
        if frameVertexBuffer == nil || frameVertexBuffer!.length < requiredLength {
            let nextLength = max(requiredLength, max(frameVertexBuffer?.length ?? 0, 8 * 1024 * 1024) * 2)
            frameVertexBuffer = device.makeBuffer(length: nextLength, options: .storageModeShared)
            frameVertexOffset = 0
            alignedOffset = 0
            requiredLength = length
        }
        guard let buffer = frameVertexBuffer else { return nil }
        let offset = alignedOffset
        values.withUnsafeBytes { source in
            guard let baseAddress = source.baseAddress else { return }
            buffer.contents()
                .advanced(by: offset)
                .copyMemory(from: baseAddress, byteCount: length)
        }
        frameVertexOffset = offset + length
        return (buffer, offset)
    }

    private func pixelPoint(
        from point: Point2D,
        transformChain: [RenderNode] = [],
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> SIMD2<Float> {
        let viewPoint = viewport.viewPoint(from: transformedPoint(point, through: transformChain))
        return SIMD2<Float>(
            Float(viewPoint.x) * pixelScale.x,
            Float(viewPoint.y) * pixelScale.y
        )
    }

    private func transformedPoint(_ point: Point2D, through transformChain: [RenderNode]) -> Point2D {
        if let nodeID = transformChain.last?.id,
           let transform = activeCompiledWorldTransforms?[nodeID] {
            return transform.applying(to: point)
        }
        // Keep the non-compiled path bit-for-bit consistent with
        // WorldTransform.local(for:).  The renderer's Metal world matrix
        // negates imported Sketch rotation in the y-down document space.
        return transformChain.reduce(point) { current, node in
            let transform = node.transform
            let center = node.bounds.center
            let radians = -transform.rotation * Double.pi / 180
            let rotated: Point2D
            if transform.rotation == 0 {
                rotated = current
            } else {
                let dx = current.x - center.x
                let dy = current.y - center.y
                rotated = Point2D(
                    x: center.x + dx * cos(radians) - dy * sin(radians),
                    y: center.y + dx * sin(radians) + dy * cos(radians)
                )
            }
            return Point2D(
                x: center.x + (rotated.x - center.x) * transform.scale.width,
                y: center.y + (rotated.y - center.y) * transform.scale.height
            )
        }
    }

    private func imageDestinationRect(for contentMode: ImageContentMode, texture: MTLTexture, bounds: Rect2D) -> Rect2D {
        let imageSize = Size2D(width: Double(texture.width), height: Double(texture.height))
        guard imageSize.width > 0, imageSize.height > 0, bounds.size.width > 0, bounds.size.height > 0 else {
            return bounds
        }

        switch contentMode {
        case .fit:
            let scale = min(bounds.size.width / imageSize.width, bounds.size.height / imageSize.height)
            let width = imageSize.width * scale
            let height = imageSize.height * scale
            return Rect2D(
                origin: Point2D(x: bounds.minX + (bounds.size.width - width) / 2, y: bounds.minY + (bounds.size.height - height) / 2),
                size: Size2D(width: width, height: height)
            )
        case .fill, .crop:
            let scale = max(bounds.size.width / imageSize.width, bounds.size.height / imageSize.height)
            let width = imageSize.width * scale
            let height = imageSize.height * scale
            return Rect2D(
                origin: Point2D(x: bounds.minX + (bounds.size.width - width) / 2, y: bounds.minY + (bounds.size.height - height) / 2),
                size: Size2D(width: width, height: height)
            )
        case .tile:
            return bounds
        }
    }

    private func imageTexture(for image: ImageData) -> MTLTexture? {
        if let cached = imageTextureCache[image] {
            return cached
        }
        guard let data = image.data,
              let cgImage = decodedImage(from: data) else {
#if DEBUG
            let name = image.fileName ?? "<unnamed>"
            print("[CanvasImage] missing source bytes name=\(name)")
#endif
            return nil
        }

        guard cgImage.width <= 16_384,
              cgImage.height <= 16_384 else {
#if DEBUG
            let name = image.fileName ?? "<unnamed>"
            print("[CanvasImage] rejected oversized source name=\(name) decoded=\(cgImage.width)x\(cgImage.height) maximum=16384")
#endif
            return nil
        }

        let texture = try? textureLoader.newTexture(
            cgImage: cgImage,
            options: [
                // Preserve the source sRGB interpretation through the Metal
                // texture upload, while using the same decoded-image path as
                // ordinary bitmap nodes.
                .SRGB: true,
                .origin: MTKTextureLoader.Origin.topLeft
            ]
        )
        if texture == nil {
#if DEBUG
            let name = image.fileName ?? "<unnamed>"
            print("[CanvasImage] Metal texture upload failed name=\(name)")
#endif
        }
        if let texture {
            imageTextureCache[image] = texture
        }
        return texture
    }

    private func patternTexture(for image: ImageData) -> MTLTexture? {
        if let cached = patternTextureCache[image] {
            return cached
        }
        let sourceKind = image.data == nil ? "missing" : "embedded"
        let fileName = image.fileName ?? "<none>"
        let sourceData = image.data
        let byteCount = sourceData?.count ?? 0
        guard let data = sourceData,
              let cgImage = decodedImage(from: data) else {
#if DEBUG
            print("[FillResourceTrace] decode-failed source=\(sourceKind) file=\(fileName) bytes=\(byteCount)")
#endif
            return nil
        }
        guard cgImage.width <= 16_384,
              cgImage.height <= 16_384 else {
#if DEBUG
            print("[FillResourceTrace] rejected oversized source file=\(fileName) decoded=\(cgImage.width)x\(cgImage.height) maximum=16384")
#endif
            return nil
        }
        let texture = try? textureLoader.newTexture(
            cgImage: cgImage,
            options: [
                .SRGB: true,
                .origin: MTKTextureLoader.Origin.topLeft
            ]
        )
#if DEBUG
        let metalSize = texture.map { "\($0.width)x\($0.height)" } ?? "nil"
        print("[FillResourceTrace] texture-loaded source=\(sourceKind) file=\(fileName) bytes=\(byteCount) decoded=\(cgImage.width)x\(cgImage.height) metal=\(metalSize) token=\(imageResourceToken(image))")
#endif
        if let texture {
            patternTextureCache[image] = texture
        }
        return texture
    }

    /// Decode image resources by their serialized content, not by their file
    /// extension. Sketch may store an EPS resource with a TIFF preview in the
    /// `images` directory while retaining a `.png` filename. ImageIO rejects
    /// the DOS-EPS wrapper, but its explicitly-described TIFF preview is a
    /// valid image resource and is what Sketch uses when the preview is
    /// available. Normal bitmap formats still take the direct ImageIO path.
    private func decodedImage(from data: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, [
               kCGImageSourceShouldCache: true
           ] as CFDictionary) {
            return metalCompatibleImage(from: image)
        }

        // NSBitmapImageRep is a second content-based decoder for TIFF
        // variants that ImageIO may reject (notably palette TIFF previews).
        // It does not inspect the filename and does not alter the source
        // resource; it only produces the immutable CGImage used by Metal.
        if let bitmap = NSBitmapImageRep(data: data), let image = bitmap.cgImage {
            return metalCompatibleImage(from: image)
        }

        guard let preview = embeddedTIFFPreview(in: data),
              let image = decodedImage(from: preview) else {
            return nil
        }
        return image
    }

    /// Convert indexed/palette previews to an ordinary premultiplied RGBA
    /// image before handing them to MTKTextureLoader. The Dribbble asset's
    /// TIFF preview is an 8-bit indexed CGImage with no color space; accepting
    /// that object directly can make texture creation fail even though image
    /// decoding succeeded.
    private func metalCompatibleImage(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// DOS EPS stores the TIFF preview offset and length in its fixed header.
    /// Parse and validate those fields rather than assuming a filename or a
    /// fixed offset, so this applies to every Sketch EPS/TIFF asset.
    private func embeddedTIFFPreview(in data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 30,
              Array(bytes[0..<4]) == [0xC5, 0xD0, 0xD3, 0xC6] else {
            return nil
        }

        func littleEndianUInt32(at offset: Int) -> UInt32 {
            UInt32(bytes[offset]) |
                (UInt32(bytes[offset + 1]) << 8) |
                (UInt32(bytes[offset + 2]) << 16) |
                (UInt32(bytes[offset + 3]) << 24)
        }

        let offset = Int(littleEndianUInt32(at: 20))
        let length = Int(littleEndianUInt32(at: 24))
        guard offset >= 0, length > 0,
              offset <= bytes.count, length <= bytes.count - offset,
              offset + 4 <= bytes.count else {
            return nil
        }

        let signature = Array(bytes[offset..<min(offset + 4, bytes.count)])
        guard signature == [0x49, 0x49, 0x2A, 0x00] ||
              signature == [0x4D, 0x4D, 0x00, 0x2A] else {
            return nil
        }
        return Data(bytes[offset..<(offset + length)])
    }

#if DEBUG
    private func imageResourceToken(_ image: ImageData) -> String {
        guard let data = image.data else { return "missing" }
        var hash: UInt64 = 1469598103934665603
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    private func logPatternResourceBinding(
        node: RenderNode,
        image: ImageData,
        texture: MTLTexture?,
        patternFillType: UInt32,
        patternTileScale: Float
    ) {
        let fileName = image.fileName ?? "<none>"
        let token = imageResourceToken(image)
        let metalSize = texture.map { "\($0.width)x\($0.height)" } ?? "nil"
        let key = "\(node.id)-\(fileName)-\(token)-\(patternFillType)-\(patternTileScale)"
        guard patternResourceDiagnosticsLogged.insert(key).inserted else { return }
        let source = image.data == nil ? "missing" : "embedded"
        print("[FillResourceTrace] binding node=\(node.name) id=\(node.id) source=\(source) file=\(fileName) token=\(token) patternType=\(patternFillType) tileScale=\(patternTileScale) metal=\(metalSize)")
    }
#endif

    private func textTexture(
        for node: RenderNode,
        text: TextData,
        pixelScale: SIMD2<Float>
    ) -> MTLTexture? {
        let bounds = node.bounds.normalized
        let renderedContent: String
        switch text.textTransform {
        case 1:
            renderedContent = text.content.uppercased()
        case 2:
            renderedContent = text.content.lowercased()
        default:
            renderedContent = text.content
        }
        let scaleX = max(pixelScale.x, 1)
        let scaleY = max(pixelScale.y, 1)
        let height = max(1, Int(ceil(bounds.size.height * CGFloat(scaleY))))
        let textColor = textColorValue(for: node)
        let textOpacity = textOpacity(for: node)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = text.horizontalAlignment.nsTextAlignment
        paragraphStyle.baseWritingDirection = .leftToRight
        paragraphStyle.lineSpacing = CGFloat(text.lineSpacing) * CGFloat(scaleY)
        if let lineHeight = text.lineHeight {
            let scaledLineHeight = CGFloat(lineHeight) * CGFloat(scaleY)
            paragraphStyle.minimumLineHeight = scaledLineHeight
            paragraphStyle.maximumLineHeight = scaledLineHeight
        }
        let hasExplicitLineBreaks = renderedContent.contains("\n")
        if !text.isFixedWidth {
            // Sketch auto-width text (textBehaviour=0) may contain explicit
            // line breaks, but it is not a constrained text box.
            paragraphStyle.lineBreakMode = .byClipping
        } else {
            // Only fixed-width text boxes wrap to their serialized frame.
            paragraphStyle.lineBreakMode = .byWordWrapping
        }
        let fontSize = CGFloat(max(text.fontSize, 1)) * CGFloat(scaleY)
        let font: NSFont
        if let descriptor = embeddedFontDescriptors[text.fontName] {
            font = NSFont(descriptor: descriptor, size: fontSize)
                ?? NSFont.systemFont(ofSize: fontSize, weight: .regular)
        } else {
            // Some Sketch packages reference an installed font without
            // embedding it. Preserve the text layer with a system fallback
            // when that font is unavailable on this machine.
            font = NSFont(name: text.fontName, size: fontSize)
                ?? NSFont.systemFont(ofSize: fontSize, weight: .regular)
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: nsColor(from: textColor, alphaMultiplier: textOpacity),
            .paragraphStyle: paragraphStyle,
            .kern: CGFloat(text.kerning) * CGFloat(scaleX)
        ]
        if !text.fontFeatures.isEmpty {
            attributes[NSAttributedString.Key(rawValue: kCTFontFeatureSettingsAttribute as String)] = text.fontFeatures.map {
                [
                    kCTFontFeatureTypeIdentifierKey as String: $0.typeIdentifier,
                    kCTFontFeatureSelectorIdentifierKey as String: $0.selectorIdentifier
                ]
            }
        }
        let baseAttributed = NSAttributedString(
            string: renderedContent.isEmpty ? " " : renderedContent,
            attributes: attributes
        )
        let richAttributed = NSMutableAttributedString(attributedString: baseAttributed)
        // Sketch stores mixed colors as attributed-string runs. The layer's
        // encodedAttributes color is only the fallback/first run color and
        // must not be applied to the complete string.
        for run in text.colorRuns {
            let start = max(0, min(run.location, richAttributed.length))
            let end = max(start, min(start + run.length, richAttributed.length))
            guard end > start else { continue }
            richAttributed.addAttribute(
                .foregroundColor,
                value: nsColor(from: run.color, alphaMultiplier: run.opacity),
                range: NSRange(location: start, length: end - start)
            )
        }
        let attributed: NSAttributedString = richAttributed
        // A fixed-width Sketch text layer is always a text-box layout, even
        // when its current content happens to fit on one line. The box is
        // the serialized layout contract: it controls wrapping, paragraph
        // alignment, and vertical placement. Do not switch based on the
        // current string width, because that makes a paragraph change its
        // layout algorithm merely because a font fallback reports a
        // different advance.
        let usesTextFrame = text.isFixedWidth || hasExplicitLineBreaks
        let lineWidth: CGFloat
        if text.isFixedWidth {
            lineWidth = bounds.size.width * CGFloat(scaleX)
        } else if hasExplicitLineBreaks {
            // Auto-width multiline text uses the widest explicit line as its
            // layout width. This preserves Sketch's paragraph alignment
            // anchor instead of forcing every line into the source frame.
            let widths = renderedContent
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { lineText in
                    let line = CTLineCreateWithAttributedString(
                        NSAttributedString(string: String(lineText), attributes: attributes) as CFAttributedString
                    )
                    return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                }
            lineWidth = max(bounds.size.width * CGFloat(scaleX), widths.max() ?? 0)
        } else {
            let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
            let typographicWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            // CoreText's typographic advance is not necessarily the visible
            // glyph extent. In particular, Sketch point text with an
            // uppercase transform or a substituted font can overhang that
            // advance by enough to clip its last glyph in the text texture.
            // Preserve Sketch's serialized glyph frame and make the Metal
            // texture large enough for the actual CoreText path bounds.
            let visibleWidth = max(glyphBounds.maxX, typographicWidth) - min(glyphBounds.minX, 0)
            let serializedGlyphRight = text.glyphBounds.map {
                CGFloat($0.origin.x + $0.size.width) * CGFloat(scaleX)
            } ?? 0
            lineWidth = max(
                bounds.size.width * CGFloat(scaleX),
                ceil(visibleWidth),
                ceil(serializedGlyphRight)
            )
        }
        let width = max(1, Int(ceil(lineWidth)))
        let key = TextTextureKey(
            content: renderedContent,
            isFixedWidth: text.isFixedWidth,
            usesTextFrame: usesTextFrame,
            fontName: text.fontName,
            fontSize: text.fontSize,
            fontWeight: text.fontWeight,
            lineSpacing: text.lineSpacing,
            lineHeight: text.lineHeight,
            glyphBounds: text.glyphBounds,
            lineSpacingBehaviour: text.lineSpacingBehaviour,
            kerning: text.kerning,
            fontFeatures: text.fontFeatures,
            horizontalAlignment: text.horizontalAlignment,
            verticalAlignment: text.verticalAlignment,
            width: width,
            height: height,
            color: textColor,
            opacity: textOpacity,
            colorRuns: text.colorRuns,
            pixelScaleX: scaleX,
            pixelScaleY: scaleY
        )
        if let cached = textTextureCache[key] {
            return cached
        }

        let imageSize = CGSize(width: width, height: height)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            nil,
            CGSize(width: imageSize.width, height: .greatestFiniteMagnitude),
            nil
        )
        let minimumLineHeight = max(
            fontSize + CGFloat(text.lineSpacing) * CGFloat(scaleY),
            CGFloat(text.lineHeight ?? 0) * CGFloat(scaleY)
        )
        let explicitLineHeight = minimumLineHeight * CGFloat(max(renderedContent.split(separator: "\n", omittingEmptySubsequences: false).count, 1))
        let suggestedHeight = max(ceil(suggested.height), ceil(explicitLineHeight))
        // A single-line Sketch text layer is vertically aligned inside its
        // stored frame. Using the framesetter's smaller suggested height as
        // the drawing path can clip normal-size menu labels completely when
        // the layer is later scaled by a symbol instance. Keep the full layer
        // frame for single-line text; multiline text retains its measured
        // frame so wrapping behavior is unchanged.
        let frameHeight = usesTextFrame
            ? min(max(suggestedHeight, 1), imageSize.height)
            : imageSize.height
        let frameOriginY: CGFloat
        switch text.verticalAlignment {
        case .top:
            // CoreText's frame coordinates are flipped by the drawing
            // transform below. In that coordinate system an origin of zero
            // places the first line at the top of the texture. Using the
            // remaining height here reverses Sketch's top alignment and
            // makes taller text blocks appear lower than shorter ones.
            frameOriginY = 0
        case .middle:
            frameOriginY = (imageSize.height - frameHeight) / 2
        case .bottom:
            frameOriginY = imageSize.height - frameHeight
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() as CGColorSpace?,
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.setFillColor(CGColor.clear)
        context.fill(CGRect(origin: .zero, size: imageSize))
        // Sketch keeps font smoothing enabled when rasterizing text. An
        // offscreen transparent CGContext does not inherit the window's text
        // smoothing state, which can make the whole glyph coverage lighter,
        // not just its outer edge.
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)
        context.setShouldSubpixelPositionFonts(true)
        context.saveGState()
        context.textMatrix = .identity
        if !usesTextFrame {
            let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
            // A single-line layer is not a multi-line layout frame. Draw the
            // line directly so its stored frame remains the layout contract.
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let x: CGFloat
            let lineBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            switch text.horizontalAlignment {
            case .left:
                // Sketch serializes the visible glyph bounds separately from
                // the text frame. Point text is anchored by that source
                // geometry; align the rendered visible left edge to the
                // serialized visible left edge. Center-aligning the glyph
                // bounds makes strings with different widths acquire
                // different left offsets when CoreText uses a fallback face.
                if let glyphBounds = text.glyphBounds {
                    let sourceGlyphMinX = CGFloat(glyphBounds.origin.x) * CGFloat(scaleX)
                    // The serialized glyph bounds provide the point-text
                    // anchor, but an unavailable Sketch font may resolve to
                    // a wider local face. Keep that anchor whenever it fits;
                    // otherwise clamp it to the actual texture extent so no
                    // first or last glyph is rasterized outside the image.
                    let anchoredX = sourceGlyphMinX - lineBounds.minX
                    let maximumX = max(imageSize.width - lineBounds.maxX, 0)
                    x = min(max(anchoredX, 0), maximumX)
                } else {
                    x = 0
                }
            case .center:
                x = max((imageSize.width - lineWidth) * 0.5, 0)
            case .right:
                x = max(imageSize.width - lineWidth, 0)
            case .justified:
                x = 0
            }
            // Font ascender/descender are layout metrics, not guaranteed
            // glyph bounds. Some installed or embedded faces overhang those
            // metrics, so placing a top-aligned line at `height - ascender`
            // can cut off its upper pixels. Anchor using CoreText's actual
            // line bounds and leave a small raster padding on every edge.
            let rasterPadding = max(1, ceil(CGFloat(scaleY) * 0.5))
            let minimumBaseline = rasterPadding - lineBounds.minY
            let maximumBaseline = max(
                minimumBaseline,
                imageSize.height - rasterPadding - lineBounds.maxY
            )
            let baseline: CGFloat
            switch text.verticalAlignment {
            case .top:
                baseline = maximumBaseline
            case .middle:
                baseline = min(
                    max((imageSize.height - lineBounds.minY - lineBounds.maxY) * 0.5, minimumBaseline),
                    maximumBaseline
                )
            case .bottom:
                baseline = minimumBaseline
            }
            let adjustedBaseline: CGFloat
            if let glyphBounds = text.glyphBounds {
                let sourceGlyphCenter = (CGFloat(glyphBounds.origin.y) + CGFloat(glyphBounds.size.height) * 0.5) * CGFloat(scaleY)
                let targetCenterFromBottom = imageSize.height - sourceGlyphCenter
                let renderedGlyphCenter = (lineBounds.minY + lineBounds.maxY) * 0.5
                adjustedBaseline = min(
                    max(targetCenterFromBottom - renderedGlyphCenter, minimumBaseline),
                    maximumBaseline
                )
            } else {
                adjustedBaseline = baseline
            }
            context.translateBy(x: 0, y: imageSize.height)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = CGPoint(x: x, y: adjustedBaseline)
            CTLineDraw(line, context)
        } else {
            let frameRect = CGRect(x: 0, y: frameOriginY, width: imageSize.width, height: frameHeight)
            // Sketch's glyph bounds include a positive vertical origin. Give
            // CoreText the same amount of room below the baseline; otherwise
            // the final line of a fixed-height text box is clipped even when
            // the serialized frame is tall enough for it.
            let bottomLayoutInset = max(CGFloat(text.glyphBounds?.origin.y ?? 0) * CGFloat(scaleY), 0)
            let framePathRect = CGRect(
                x: 0,
                y: -bottomLayoutInset,
                width: frameRect.width,
                height: frameRect.height + bottomLayoutInset
            )
            let framePath = CGPath(rect: framePathRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributed.length), framePath, nil)
            context.translateBy(x: frameRect.minX, y: frameRect.maxY)
            context.scaleBy(x: 1, y: -1)
            CTFrameDraw(frame, context)
        }
        context.restoreGState()

        guard let cgImage = context.makeImage() else {
            return nil
        }
        guard cgImage.width <= 16_384,
              cgImage.height <= 16_384 else {
#if DEBUG
            print("[CanvasText] rejected oversized text texture node=\(node.id) rendered=\(cgImage.width)x\(cgImage.height) maximum=16384")
#endif
            return nil
        }
        let texture: MTLTexture?
        do {
            texture = try textureLoader.newTexture(
                cgImage: cgImage,
                options: [
                    // CoreText has already premultiplied the glyph color in
                    // its sRGB bitmap. Keep the bytes untouched here; the
                    // text fragment shader restores and linearizes them.
                    .SRGB: false,
                    .origin: MTKTextureLoader.Origin.topLeft
                ]
            )
        } catch {
            return nil
        }
        if let texture {
            textTextureCache[key] = texture
        }
        return texture
    }

    private func textColorValue(for node: RenderNode) -> ColorValue {
        node.fills.first(where: { $0.enabled })?.color ?? .rgba(0, 0, 0, 1)
    }

    private func textOpacity(for node: RenderNode) -> Double {
        node.fills.first(where: { $0.enabled })?.opacity ?? 1
    }

    private func effectiveOpacity(for node: RenderNode) -> Double {
        effectiveLocalOpacity(for: node)
    }

    private func effectiveOpacity(for node: RenderNode, ancestry: [RenderNode]) -> Double {
        let inheritedOpacity = ancestry.reduce(1.0) { result, ancestor in
            result * effectiveLocalOpacity(for: ancestor)
        }
        return inheritedOpacity * effectiveLocalOpacity(for: node)
    }

    private func effectiveLocalOpacity(for node: RenderNode) -> Double {
        node.effects.reduce(clamp01(node.opacity)) { opacity, effect in
            guard effect.enabled else { return opacity }
            switch effect.kind {
            case .fade:
                return opacity * clamp01(effect.opacity)
            case .shadow, .innerShadow, .glass, .layerBlur, .backgroundBlur, .motionBlur, .zoomBlur:
                return opacity
            }
        }
    }

    private struct RenderedEffectTexture {
        var texture: MTLTexture
        var bounds: Rect2D
    }

    private func renderedEffectTexture(
        for node: RenderNode,
        ancestry: [RenderNode],
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> RenderedEffectTexture? {
        let effects = node.effects.filter(\.enabled)
        let imageEffects = effects.filter { $0.kind.isLayerImageEffect }
        guard !imageEffects.isEmpty else { return nil }

        var renderBounds = subtreeBounds(for: node, ancestry: ancestry).normalized
        let padding = subtreeEffectPadding(for: node)
        if padding > 0 {
            renderBounds = Rect2D(
                origin: Point2D(x: renderBounds.minX - padding, y: renderBounds.minY - padding),
                size: Size2D(width: renderBounds.size.width + padding * 2, height: renderBounds.size.height + padding * 2)
            ).normalized
        }

        let cacheKey = EffectTextureKey(
            nodeID: node.id,
            bounds: renderBounds,
            pixelScaleX: pixelScale.x,
            pixelScaleY: pixelScale.y
        )
        if let cached = effectTextureCache[cacheKey] {
            return cached
        }

        guard let baseTexture = renderNodeTexture(
            for: node,
            ancestry: ancestry,
            renderBounds: renderBounds,
            viewport: viewport,
            pixelScale: pixelScale
        ) else {
#if DEBUG
            if Self.verboseTraceEnabled && node.name == "Dept" {
                print("[DeptTrace] renderNodeTexture returned nil")
            }
#endif
            return nil
        }
#if DEBUG
        if Self.verboseTraceEnabled && node.name == "Dept" {
            print("[DeptTrace] effectTexture base=\(baseTexture.width)x\(baseTexture.height) renderBounds=(\(renderBounds.minX),\(renderBounds.minY),\(renderBounds.maxX),\(renderBounds.maxY)) layerBlur=\(imageEffects.contains { $0.kind == .layerBlur })")
        }
#endif

        // Keep the effect chain on the Metal queue. The base render command
        // is committed first, then the optional blur command is committed on
        // the same queue; the frame command is committed after both. This
        // preserves resource ordering without blocking the main thread.
        guard let effectCommandBuffer = commandQueue.makeCommandBuffer() else {
            return nil
        }
        perfAuxiliaryCommandBuffers += 1
        let texture: MTLTexture
        if imageEffects.contains(where: { $0.kind == .layerBlur }) {
            let effectPixelScale = pixelScale * Float(max(viewport.zoomScale, 0.0001))
            texture = makeBlurredBackdropTexture(
                from: baseTexture,
                radius: imageEffects.first(where: { $0.kind == .layerBlur })?.blur ?? 0,
                pixelScale: effectPixelScale,
                commandBuffer: effectCommandBuffer
            ) ?? baseTexture
        } else {
            texture = baseTexture
        }
        effectCommandBuffer.commit()
        let rendered = RenderedEffectTexture(texture: texture, bounds: renderBounds)
        effectTextureCache[cacheKey] = rendered
        return rendered
    }

    private func renderNodeTexture(
        for node: RenderNode,
        ancestry: [RenderNode],
        renderBounds: Rect2D,
        viewport: CanvasViewport,
        pixelScale: SIMD2<Float>
    ) -> MTLTexture? {
#if DEBUG
#endif
        let renderScale = max(viewport.zoomScale, 0.0001)
        let width = max(1, Int(ceil(renderBounds.size.width * renderScale * Double(max(pixelScale.x, 1)))))
        let height = max(1, Int(ceil(renderBounds.size.height * renderScale * Double(max(pixelScale.y, 1)))))
        guard let colorTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .bgra8Unorm),
              let depthStencilTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .depth32Float_stencil8) else {
            return nil
        }

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let descriptor = makeOffscreenRenderPassDescriptor(colorTexture: colorTexture, depthStencilTexture: depthStencilTexture),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return nil
        }
        perfAuxiliaryCommandBuffers += 1

        let offscreenViewport = CanvasViewport(
            // renderBounds is already in document/world coordinates. The
            // offscreen pass must map that rectangle to texture pixel (0, 0)
            // directly; adding the visible canvas origin a second time moves
            // layer-blurred nodes outside their effect texture.
            origin: Point2D(x: renderBounds.minX, y: renderBounds.minY),
            zoomScale: viewport.zoomScale,
            viewportSize: renderBounds.size
        )
        var uniforms = Uniforms(
            viewportSize: SIMD2<Float>(Float(width), Float(height)),
            cameraOrigin: SIMD2<Float>(Float(offscreenViewport.origin.x), Float(offscreenViewport.origin.y)),
            cameraScale: SIMD2<Float>(
                Float(offscreenViewport.zoomScale) * pixelScale.x,
                Float(offscreenViewport.zoomScale) * pixelScale.y
            )
        )
        encoder.setRenderPipelineState(colorPipelineState)
        activePipelineState = colorPipelineState
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        let previousCompiledTransforms = activeCompiledWorldTransforms
        let previousStaticCaptureState = isCapturingStaticScene
        let previousFrameUniforms = activeFrameUniforms
        // This is a nested GPU render pass used to produce the node's layer
        // effect texture. Its geometry, stencil operations, and shadows must
        // be encoded into this offscreen encoder only. If the outer static
        // scene capture state leaks in, drawShadowMask/drawMeshToStencil
        // append commands to the outer ICB cache while rendering this pass;
        // the cached vertex offsets and command order then no longer describe
        // the drawable scene, which can make Dept disappear on replay.
        isCapturingStaticScene = false
        // Shadow/texture helpers read this shared frame-uniform value when
        // they encode their own vertex/fragment bindings. During a nested
        // layer-effect pass it must describe the offscreen texture, not the
        // visible canvas camera; otherwise the layer's shadow is projected
        // outside the texture and only a faint edge survives composition.
        activeFrameUniforms = uniforms
        activeCompiledWorldTransforms = nil
        defer {
            activeFrameUniforms = previousFrameUniforms
            isCapturingStaticScene = previousStaticCaptureState
            activeCompiledWorldTransforms = previousCompiledTransforms
        }
        // Sketch applies a layer's opacity after its layer-blur filter. Keep
        // the source raster opaque here so Gaussian convolution does not
        // dilute the color before the final source-over operation.
        var effectSourceNode = node
        effectSourceNode.opacity = 1
        drawNodeTree(
            effectSourceNode,
            ancestry: ancestry,
            clipDepth: 0,
            suppressOwnImageEffects: true,
            in: encoder,
            viewport: offscreenViewport,
            pixelScale: pixelScale,
            overlay: .empty
        )
        flushGeometryBatch(in: encoder)
        encoder.endEncoding()
        commandBuffer.commit()
        return colorTexture
    }

    func exportNodeImage(for nodeID: NodeID, in scene: RenderScene, scale: Double) -> CGImage? {
        guard scale.isFinite, scale > 0 else { return nil }

        func findNode(
            in nodes: [RenderNode],
            ancestry: [RenderNode]
        ) -> (node: RenderNode, ancestry: [RenderNode])? {
            for node in nodes {
                if node.id == nodeID { return (node, ancestry) }
                if let match = findNode(in: node.children, ancestry: ancestry + [node]) {
                    return match
                }
            }
            return nil
        }

        guard let match = findNode(in: scene.rootNodes, ancestry: []) else { return nil }

        func contentBounds(for node: RenderNode, ancestry: [RenderNode]) -> Rect2D {
            let chain = ancestry + [node]
            var bounds = transformedBounds(node.bounds, through: chain)
            for child in node.children {
                bounds = bounds.union(contentBounds(for: child, ancestry: chain))
            }
            return bounds
        }

        func maximumStrokeWidth(in node: RenderNode) -> Double {
            let ownWidth = node.strokes.filter(\.enabled).map(\.width).max() ?? 0
            return node.children.reduce(ownWidth) { max($0, maximumStrokeWidth(in: $1)) }
        }

        func exportEffectPadding(in node: RenderNode) -> Double {
            var padding: Double = 0
            for effect in node.effects where effect.enabled {
                switch effect.kind {
                case .shadow, .innerShadow:
                    padding = max(padding, effect.blur + max(abs(effect.offsetX), abs(effect.offsetY)) + effect.spread + 4)
                case .backgroundBlur, .glass, .layerBlur, .motionBlur, .zoomBlur, .fade:
                    padding = max(padding, effect.blur + 8)
                }
            }
            return node.children.reduce(padding) { max($0, exportEffectPadding(in: $1)) }
        }

        var bounds = contentBounds(for: match.node, ancestry: match.ancestry).normalized
        let padding = exportEffectPadding(in: match.node) + maximumStrokeWidth(in: match.node)
        if padding > 0 {
            bounds = Rect2D(
                origin: Point2D(x: bounds.minX - padding, y: bounds.minY - padding),
                size: Size2D(width: bounds.size.width + padding * 2, height: bounds.size.height + padding * 2)
            ).normalized
        }

        let widthValue = ceil(bounds.size.width * scale)
        let heightValue = ceil(bounds.size.height * scale)
        let maximumDimension = 16_384.0
        let maximumPixelCount = 64.0 * 1024 * 1024
        guard widthValue.isFinite, heightValue.isFinite,
              widthValue >= 1, heightValue >= 1,
              widthValue <= maximumDimension, heightValue <= maximumDimension,
              widthValue * heightValue <= maximumPixelCount else {
            print("[MetalExport] rejected dimensions \(widthValue)x\(heightValue)")
            return nil
        }
        let width = Int(widthValue)
        let height = Int(heightValue)
        let bytesPerRow = width * 4
        let byteCount = bytesPerRow * height

        guard let colorTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .bgra8Unorm),
              let depthStencilTexture = makeOffscreenTexture(width: width, height: height, pixelFormat: .depth32Float_stencil8),
              let readbackBuffer = device.makeBuffer(length: byteCount, options: .storageModeShared),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let descriptor = makeOffscreenRenderPassDescriptor(
                colorTexture: colorTexture,
                depthStencilTexture: depthStencilTexture
              ),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            print("[MetalExport] unable to allocate export render target")
            return nil
        }

        let exportViewport = CanvasViewport(
            origin: Point2D(x: bounds.minX, y: bounds.minY),
            zoomScale: 1,
            viewportSize: bounds.size
        )
        var uniforms = Uniforms(
            viewportSize: SIMD2<Float>(Float(width), Float(height)),
            cameraOrigin: SIMD2<Float>(Float(bounds.minX), Float(bounds.minY)),
            cameraScale: SIMD2<Float>(repeating: Float(scale))
        )

        let previousPipelineState = activePipelineState
        let previousFrameUniforms = activeFrameUniforms
        let previousCompiledTransforms = activeCompiledWorldTransforms
        let previousStaticCaptureState = isCapturingStaticScene
        activePipelineState = colorPipelineState
        activeFrameUniforms = uniforms
        activeCompiledWorldTransforms = nil
        isCapturingStaticScene = false
        beginFrameVertexArena(commandBuffer: commandBuffer)
        encoder.setRenderPipelineState(colorPipelineState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setDepthStencilState(contentStencilState)
        encoder.setStencilReferenceValue(0)
        drawNodeTree(
            match.node,
            ancestry: match.ancestry,
            clipDepth: 0,
            in: encoder,
            viewport: exportViewport,
            pixelScale: SIMD2<Float>(repeating: Float(scale)),
            overlay: .empty,
            completeRender: true
        )
        flushGeometryBatch(in: encoder)
        encoder.endEncoding()

        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            commandBuffer.commit()
            activePipelineState = previousPipelineState
            activeFrameUniforms = previousFrameUniforms
            activeCompiledWorldTransforms = previousCompiledTransforms
            isCapturingStaticScene = previousStaticCaptureState
            print("[MetalExport] unable to create readback pass")
            return nil
        }
        blit.copy(
            from: colorTexture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: readbackBuffer,
            destinationOffset: 0,
            destinationBytesPerRow: bytesPerRow,
            destinationBytesPerImage: byteCount
        )
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        activePipelineState = previousPipelineState
        activeFrameUniforms = previousFrameUniforms
        activeCompiledWorldTransforms = previousCompiledTransforms
        isCapturingStaticScene = previousStaticCaptureState

        guard commandBuffer.status == .completed,
              let dataProvider = CGDataProvider(data: Data(bytes: readbackBuffer.contents(), count: byteCount) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.linearSRGB) else {
            print("[MetalExport] command buffer failed: \(String(describing: commandBuffer.error))")
            return nil
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            .union(.byteOrder32Little)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: dataProvider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func makeOffscreenTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
        // Metal's guaranteed 2D texture limit for the target macOS devices.
        // Oversized effect bounds are skipped instead of reaching validation.
        let maxTextureDimension = 16_384
        guard width > 0, height > 0,
              width <= maxTextureDimension,
              height <= maxTextureDimension else {
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        if pixelFormat == .depth32Float_stencil8 {
            descriptor.usage.insert(.renderTarget)
        }
        return device.makeTexture(descriptor: descriptor)
    }

    private func makeOffscreenRenderPassDescriptor(
        colorTexture: MTLTexture,
        depthStencilTexture: MTLTexture
    ) -> MTLRenderPassDescriptor? {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = colorTexture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        descriptor.depthAttachment.texture = depthStencilTexture
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .dontCare
        descriptor.depthAttachment.clearDepth = 1
        descriptor.stencilAttachment.texture = depthStencilTexture
        descriptor.stencilAttachment.loadAction = .clear
        descriptor.stencilAttachment.storeAction = .dontCare
        descriptor.stencilAttachment.clearStencil = 0
        return descriptor
    }

    private func subtreeBounds(for node: RenderNode, ancestry: [RenderNode]) -> Rect2D {
        if let cached = subtreeBoundsCache[node.id] {
            return cached
        }
        var rect = transformedBounds(node.bounds, through: ancestry + [node])
        for child in node.children {
            rect = rect.union(subtreeBounds(for: child, ancestry: ancestry + [node]))
        }
        subtreeBoundsCache[node.id] = rect
        return rect
    }

    private func transformedBounds(_ bounds: Rect2D, through transformChain: [RenderNode]) -> Rect2D {
        let points = [
            Point2D(x: bounds.minX, y: bounds.minY),
            Point2D(x: bounds.maxX, y: bounds.minY),
            Point2D(x: bounds.maxX, y: bounds.maxY),
            Point2D(x: bounds.minX, y: bounds.maxY)
        ].map { transformedPoint($0, through: transformChain) }

        guard let first = points.first else { return bounds.normalized }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return Rect2D(
            origin: Point2D(x: minX, y: minY),
            size: Size2D(width: maxX - minX, height: maxY - minY)
        ).normalized
    }

    private func subtreeEffectPadding(for node: RenderNode) -> Double {
        var padding: Double = 0
        for effect in node.effects where effect.enabled {
            switch effect.kind {
            case .shadow, .innerShadow:
                padding = max(padding, effect.blur + max(abs(effect.offsetX), abs(effect.offsetY)) + effect.spread + 4)
            case .backgroundBlur, .glass, .layerBlur, .motionBlur, .zoomBlur, .fade:
                padding = max(padding, effect.blur + 8)
            }
        }
        for child in node.children {
            padding = max(padding, subtreeEffectPadding(for: child))
        }
        return max(padding, 8)
    }

    private func pipelineState(for blendMode: String, textured: Bool) -> MTLRenderPipelineState {
        let key = blendMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if textured, let pipeline = blendedTexturePipelineStates[key] {
            return pipeline
        }
        if !textured, let pipeline = blendedColorPipelineStates[key] {
            return pipeline
        }
        return textured ? texturePipelineState : colorPipelineState
    }

    private func nsColor(from value: ColorValue, alphaMultiplier: Double) -> NSColor {
        let color = color(from: value, alphaMultiplier: alphaMultiplier)
        return NSColor(
            calibratedRed: CGFloat(color.x),
            green: CGFloat(color.y),
            blue: CGFloat(color.z),
            alpha: CGFloat(color.w)
        )
    }

    private func color(for fill: FillStyle, at point: Point2D, in bounds: Rect2D, opacity nodeOpacity: Double) -> SIMD4<Float> {
        switch fill.kind {
        case .solid:
            return color(from: fill.color, alphaMultiplier: fill.opacity * nodeOpacity)
        case .pattern:
            return patternColor(for: fill.pattern, at: point, opacity: fill.opacity * nodeOpacity)
        case .image:
            return color(from: fill.color, alphaMultiplier: fill.opacity * nodeOpacity)
        case .linearGradient:
            let start = gradientPoint(fill.gradient.fromX, fill.gradient.fromY, in: bounds)
            let end = gradientPoint(fill.gradient.toX, fill.gradient.toY, in: bounds)
            let axis = SIMD2<Double>(end.x - start.x, end.y - start.y)
            let lengthSquared = max(axis.x * axis.x + axis.y * axis.y, 0.000001)
            let delta = SIMD2<Double>(point.x - start.x, point.y - start.y)
            let t = clamp01((delta.x * axis.x + delta.y * axis.y) / lengthSquared)
            return gradientColor(stops: fill.gradient.stops, position: t, opacity: fill.opacity * nodeOpacity)
        case .radialGradient:
            let center = gradientPoint(fill.gradient.fromX, fill.gradient.fromY, in: bounds)
            let end = gradientPoint(fill.gradient.toX, fill.gradient.toY, in: bounds)
            // Sketch stores gradient points in normalized layer coordinates.
            // Radial distance is measured in the layer's document-space
            // geometry, not in a unit square; restore that scale before
            // resolving the ellipse axes.
            let axis = SIMD2<Double>(
                (end.x - center.x) * bounds.size.width,
                (end.y - center.y) * bounds.size.height
            )
            let majorLength = max(hypot(axis.x, axis.y), 0.001)
            let unitAxis = axis / majorLength
            let perpendicular = SIMD2<Double>(-unitAxis.y, unitAxis.x)
            let delta = SIMD2<Double>(
                (point.x - center.x) * bounds.size.width,
                (point.y - center.y) * bounds.size.height
            )
            let major = (delta.x * unitAxis.x + delta.y * unitAxis.y) / majorLength
            let minorLength = max(majorLength * fill.gradient.ellipseLength, 0.001)
            let minor = (delta.x * perpendicular.x + delta.y * perpendicular.y) / minorLength
            let t = clamp01(hypot(major, minor))
            return gradientColor(stops: fill.gradient.stops, position: t, opacity: fill.opacity * nodeOpacity)
        case .angularGradient:
            let center = gradientPoint(fill.gradient.fromX, fill.gradient.fromY, in: bounds)
            let end = gradientPoint(fill.gradient.toX, fill.gradient.toY, in: bounds)
            let baseAngle = atan2(end.y - center.y, end.x - center.x)
            let pointAngle = atan2(point.y - center.y, point.x - center.x)
            let tau = Double.pi * 2
            let t = (pointAngle - baseAngle).truncatingRemainder(dividingBy: tau)
            let normalized = t < 0 ? t + tau : t
            return gradientColor(stops: fill.gradient.stops, position: normalized / tau, opacity: fill.opacity * nodeOpacity)
        }
    }

    private func gradientPoint(_ x: Double, _ y: Double, in bounds: Rect2D) -> Point2D {
        Point2D(
            x: bounds.minX + bounds.size.width * x,
            y: bounds.minY + bounds.size.height * y
        )
    }

    private func patternColor(for pattern: PatternFill, at point: Point2D, opacity: Double) -> SIMD4<Float> {
        let scale = max(pattern.scale, 1)
        let radians = pattern.angle * Double.pi / 180
        let cosA = cos(radians)
        let sinA = sin(radians)
        let rotated = Point2D(
            x: point.x * cosA + point.y * sinA,
            y: -point.x * sinA + point.y * cosA
        )
        let x = Int(floor(rotated.x / scale))
        let y = Int(floor(rotated.y / scale))
        let useForeground: Bool
        switch pattern.kind {
        case .checkerboard:
            useForeground = (x + y).isMultiple(of: 2)
        case .stripes:
            useForeground = x.isMultiple(of: 2)
        case .dots:
            let cx = (Double(x) + 0.5) * scale
            let cy = (Double(y) + 0.5) * scale
            useForeground = hypot(rotated.x - cx, rotated.y - cy) <= scale * 0.25
        case .noise:
            // Stable value noise: procedural, deterministic, and generated
            // from the current fragment coordinates rather than a bitmap.
            var hash = UInt64(bitPattern: Int64(x &* 0x45d9f3b ^ y &* 0x119de1f3))
            hash ^= hash >> 16
            hash &*= 0x7feb352d
            hash ^= hash >> 15
            let value = Double(hash & 0xFFFF) / 65535.0
            useForeground = value < 0.5
        }
        return useForeground
            ? color(from: pattern.foregroundColor, alphaMultiplier: pattern.foregroundOpacity * opacity)
            : color(from: pattern.backgroundColor, alphaMultiplier: pattern.backgroundOpacity * opacity)
    }

    private func gradientColor(stops: [GradientStop], position: Double, opacity: Double) -> SIMD4<Float> {
        let sortedStops = stops.sorted { $0.position < $1.position }
        guard let first = sortedStops.first else {
            return SIMD4<Float>(1, 1, 1, Float(clamp01(opacity)))
        }
        guard let last = sortedStops.last else {
            return color(from: first.color, alphaMultiplier: first.opacity * opacity)
        }
        if position <= first.position {
            return color(from: first.color, alphaMultiplier: first.opacity * opacity)
        }
        if position >= last.position {
            return color(from: last.color, alphaMultiplier: last.opacity * opacity)
        }
        for index in 0..<(sortedStops.count - 1) {
            let a = sortedStops[index]
            let b = sortedStops[index + 1]
            guard position >= a.position, position <= b.position else { continue }
            let localT = clamp01((position - a.position) / max(b.position - a.position, 0.001))
            return mix(
                color(from: a.color, alphaMultiplier: a.opacity * opacity),
                color(from: b.color, alphaMultiplier: b.opacity * opacity),
                t: Float(localT)
            )
        }
        return color(from: last.color, alphaMultiplier: last.opacity * opacity)
    }

    private func mix(_ a: SIMD4<Float>, _ b: SIMD4<Float>, t: Float) -> SIMD4<Float> {
        a + (b - a) * min(max(t, 0), 1)
    }

    private func sourceColor(_ color: SIMD4<Float>, premultiplied: Bool) -> SIMD4<Float> {
        guard premultiplied else { return color }
        return SIMD4<Float>(color.x * color.w, color.y * color.w, color.z * color.w, color.w)
    }

    private func offsetPoint(_ point: Point2D, by offset: Point2D) -> Point2D {
        Point2D(x: point.x + offset.x, y: point.y + offset.y)
    }

    private func offsetRect(_ rect: Rect2D, by offset: Point2D) -> Rect2D {
        let rect = rect.normalized
        return Rect2D(
            origin: Point2D(x: rect.origin.x + offset.x, y: rect.origin.y + offset.y),
            size: rect.size
        )
    }

    private func expandedRect(_ rect: Rect2D, by expansion: Double) -> Rect2D {
        let rect = rect.normalized
        return Rect2D(
            origin: Point2D(x: rect.origin.x - expansion, y: rect.origin.y - expansion),
            size: Size2D(width: rect.size.width + expansion * 2, height: rect.size.height + expansion * 2)
        )
    }

    /// Sketch permits negative shadow spread. Keep it signed while ensuring a
    /// contracted bounds never crosses through zero and inverts its geometry.
    private func boundedSpread(_ spread: Double, in rect: Rect2D) -> Double {
        let normalized = rect.normalized
        let maximumContraction = max(min(normalized.size.width, normalized.size.height) * 0.5 - 0.001, 0)
        return max(spread, -maximumContraction)
    }

    private func boundedSpread(_ spread: Double, in mesh: GeometryMesh) -> Double {
        guard let meshBounds = bounds(for: mesh) else { return spread }
        return boundedSpread(spread, in: meshBounds)
    }

    private func bounds(for mesh: GeometryMesh) -> Rect2D? {
        let points = mesh.contours.flatMap { $0 }
        guard let first = points.first else { return nil }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        return Rect2D(origin: Point2D(x: minX, y: minY), size: Size2D(width: maxX - minX, height: maxY - minY))
    }

    private func color(from value: ColorValue, alphaMultiplier: Double = 1) -> SIMD4<Float> {
        switch value {
        case .rgba(let red, let green, let blue, let alpha):
            let outputAlpha = clamp01(alpha * alphaMultiplier)
            return SIMD4<Float>(
                Float(clamp01(red)),
                Float(clamp01(green)),
                Float(clamp01(blue)),
                Float(outputAlpha)
            )
        case .hex(let hex):
            return color(fromHex: hex, alpha: alphaMultiplier)
        }
    }

    private func color(fromHex hex: String, alpha: Double) -> SIMD4<Float> {
        let sanitized = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&value)

        let red: Double
        let green: Double
        let blue: Double
        switch sanitized.count {
        case 3:
            red = Double((value >> 8) & 0xF) / 15
            green = Double((value >> 4) & 0xF) / 15
            blue = Double(value & 0xF) / 15
        default:
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        }

        let outputAlpha = clamp01(alpha)
        return SIMD4<Float>(
            Float(clamp01(red)),
            Float(clamp01(green)),
            Float(clamp01(blue)),
            Float(outputAlpha)
        )
    }

    private func clamp01(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
