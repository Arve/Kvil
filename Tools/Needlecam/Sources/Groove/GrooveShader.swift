/// From inside the groove. Lengths are in groove widths: a real groove is about 0.05 mm wide.
enum GrooveShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Scene {
        float4x4 see;
        float4 right, up, ahead;  // The camera's directions. w: tangents of half the field, across and up.
        float4 camera;            // Where it is. w: how far the light reaches.
        float4 rows;              // First point, points between rows, distance between points, swing.
        int4 sound;               // Where the points begin, and how many there are.
    };
    struct Turn { int first; float part, side; int grain; };
    struct Corner {
        float4 place [[position]];
        float3 at, normal;
        float2 grain;
        float deep;
    };
    constant float MOST = 0.42, LAND = 1.2;

    static float2 pointAt(device const short2 *sound, constant Scene &s, int i) {
        return i < 0 || i >= s.sound.y ? float2(0) : float2(sound[s.sound.x + i]) / 32767.0;
    }

    vertex Corner grooveCorner(uint id [[vertex_id]], uint which [[instance_id]], constant Scene &s [[buffer(0)]],
                               device const short2 *sound [[buffer(1)]], constant Turn *turns [[buffer(2)]]) {
        Turn turn = turns[which];
        float row = s.rows.x + float(id / 8) * s.rows.y;
        float at = row + turn.part, whole = floor(at), f = at - whole;
        int i = turn.first + int(whole);
        float2 a = pointAt(sound, s, i - 1), b = pointAt(sound, s, i), c = pointAt(sound, s, i + 1), d = pointAt(sound, s, i + 2);
        // A soft curve through the points.
        float2 k1 = (c - a) * 0.5, k2 = a - 2.5 * b + 2 * c - 0.5 * d, k3 = 1.5 * (b - c) + 0.5 * (d - a);
        float2 x = (((k3 * f + k2) * f + k1) * f + b) * s.rows.w / MOST;
        float2 slope = ((3 * k3 * f + 2 * k2) * f + k1) * s.rows.w / s.rows.z;
        float2 root = sqrt(1 + x * x);
        float2 wall = MOST * x / root;
        slope /= root * root * root;

        float left = -0.5 + wall.x, right = 0.5 + wall.y, middle = (left + right) / 2, deep = (right - left) / 2;
        float2 cross;
        float3 normal;
        float inside = 0, v = 0;
        switch (id % 8) {
            case 0: cross = float2(-LAND, 0); normal = float3(0, 1, 0); break;
            case 1: cross = float2(left, 0); normal = float3(0, 1, 0); v = 1; break;
            case 2: cross = float2(left, 0); normal = float3(1, 1, -slope.x); break;
            case 3: cross = float2(middle, -deep); normal = float3(1, 1, -slope.x); inside = 1; v = 1; break;
            case 4: cross = float2(middle, -deep); normal = float3(-1, 1, slope.y); inside = 1; v = 1; break;
            case 5: cross = float2(right, 0); normal = float3(-1, 1, slope.y); v = 2; break;
            case 6: cross = float2(right, 0); normal = float3(0, 1, 0); v = 2; break;
            default: cross = float2(LAND, 0); normal = float3(0, 1, 0); v = 3; break;
        }
        Corner out;
        out.at = float3(cross.x + turn.side, cross.y, row * s.rows.z);
        out.place = s.see * float4(out.at, 1);
        out.normal = normal;
        out.grain = float2((float(turn.grain) + at) * s.rows.z, v + turn.side * 7);
        out.deep = inside;
        return out;
    }

    static float hash(int2 p) {
        uint x = uint(p.x) * 374761393u + uint(p.y) * 668265263u;
        x = (x ^ (x >> 13)) * 1274126177u;
        return float((x ^ (x >> 16)) & 0xffff) / 65535.0;
    }
    static float noise(float2 p) {
        float2 w = floor(p), f = p - w;
        f = f * f * (3 - 2 * f);
        int2 i = int2(w);
        return mix(mix(hash(i), hash(i + int2(1, 0)), f.x), mix(hash(i + int2(0, 1)), hash(i + int2(1, 1)), f.x), f.y);
    }
    /// The room around: a long warm light above, and a cool one far ahead.
    static float3 room(float3 d) {
        float above = smoothstep(0.55, 0.9, d.y) * (1 - smoothstep(0.10, 0.55, abs(d.x + 0.12)));
        float front = pow(saturate(dot(d, normalize(float3(0.25, 0.16, 1)))), 14.0);
        return float3(0.004, 0.005, 0.008) + float3(1.0, 0.82, 0.60) * above * 1.5 + float3(0.35, 0.55, 1.0) * front * 1.1;
    }
    static float4 shown(float3 colour) { return float4(1 - exp(-colour * 1.7), 1); }

    fragment float4 grooveSurface(Corner in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float3 v = s.camera.xyz - in.at;
        float far = length(v);
        v /= far;
        // The skin of the material, seen only from close by.
        float near = saturate(1 - far / 4);
        float3 n = normalize(in.normal);
        if (near > 0) {
            float2 p = in.grain * float2(26, 40);
            float here = noise(p) + 0.5 * noise(p * 3.1);
            float2 bump = float2(noise(p + float2(0.35, 0)) + 0.5 * noise((p + float2(0.35, 0)) * 3.1),
                                 noise(p + float2(0, 0.35)) + 0.5 * noise((p + float2(0, 0.35)) * 3.1)) - here;
            n = normalize(n + float3(bump.y * (n.x > 0 ? 1 : -1), 0, bump.x) * 0.16 * near);
        }
        float open = mix(1.0, 0.10, in.deep * in.deep);
        float edge = 0.055 + 0.945 * pow(1 - saturate(dot(n, v)), 5.0);
        float3 colour = room(reflect(-v, n)) * edge * open * 1.5 + float3(0.006, 0.006, 0.007) * saturate(n.y) * open;
        float3 haze = float3(0.010, 0.014, 0.024);
        return shown(mix(haze, colour, exp(-far / s.camera.w)));
    }

    struct Sky { float4 place [[position]]; float2 p; };
    vertex Sky skyCorner(uint id [[vertex_id]]) {
        float2 p = float2(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0);
        return { float4(p, 1, 1), p };
    }
    fragment float4 skySurface(Sky in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float3 d = normalize(s.ahead.xyz + s.right.xyz * in.p.x * s.right.w + s.up.xyz * in.p.y * s.up.w);
        return shown(mix(float3(0.010, 0.014, 0.024), room(d) * 0.35, smoothstep(0.0, 0.25, d.y)));
    }
    """
}
