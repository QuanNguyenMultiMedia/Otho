#include <metal_stdlib>
using namespace metal;

// The red of the curve, printed like a woodblock's shaded ink: it flows in from the head when the equalizer is turned on,
// brightens from the middle line where the music is, and a point that is taken sends one ring through it.

/// - ring: where it started, its age in seconds, and how strong it is.
/// - levels: the music from low to high, 0 to 1, between the two margins.
[[ stitchable ]] half4 soundForm(float2 p, float2 size, float2 margins, half4 off, half4 red, half4 light, float heard, float2 head, float4 ring,
                                 device const float *levels, int count) {
    // How far the red has come, its edge a little uneven: in proportion, so near the head it stays round.
    float2 way = p - head * size;
    float turn = atan2(way.y, way.x);
    float far = length(way) / length(size) * (1 + 0.04 * sin(turn * 3) + 0.02 * sin(turn * 7 + 1.7));
    float edge = 0.12, front = mix(-0.05, 1.05 + edge, saturate(heard));
    float inked = 1 - smoothstep(front - edge, front, far);

    // The ring bends what it passes and lights its crest.
    float2 out = p - ring.xy;
    float away = length(out), width = 12 + 60 * ring.z;
    float crest = (away - 480 * ring.z) / width;
    float wave = ring.w * exp(-crest * crest) * exp(-3.2 * ring.z);
    float2 q = p + (away > 0.5 ? out / away : 0) * wave * 14;

    float place = saturate((q.x - margins.x) / max(size.x - margins.x - margins.y, 1.0)) * float(count - 1);
    int i = min(int(place), count - 2);
    float t = place - float(i);
    float level = mix(levels[i], levels[i + 1], t * t * (3 - 2 * t));
    float height = abs(q.y / size.y * 2 - 1);
    float glow = level > 0.01 ? pow(saturate(1 - height / (level * 1.15)), 1.4) * smoothstep(0.0, 0.35, level) : 0;

    half3 ink = mix(red.rgb, light.rgb, half(saturate(glow + wave * 0.9)));
    // Half a step of one colour, so the shade has no bands.
    float grain = fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))) - 0.5;
    // Over something else `off` is clear, and the red is as solid as it is inked.
    half solid = mix(off.a, half(1), half(inked));
    return half4(mix(off.rgb, ink, half(inked)) + half(grain / 255) * solid, solid);
}
