/// Compiled when the first record is shown, so that building needs no Metal compiler (TECH-003).
enum VinylShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float2 size;        // pixels
            float2 lightAngle;  // direction, and height above the record
            float rotation;     // radians, against the clock
            float blur;         // how far the record turns during one picture, in turns
            float rows;
            float scale;        // millimetres for each pixel
        };
        struct Corner { float4 position [[position]]; };

        vertex Corner vinylCorner(uint id [[vertex_id]]) {
            float2 place = float2((id << 1) & 2, id & 2);
            return { float4(place * 2 - 1, 0, 1) };
        }

        constant float edge = \(VinylGrooves.edge), lip = \(VinylGrooves.lip);
        constant float labelEdge = \(VinylGrooves.label), hole = \(VinylGrooves.hole);
        constant float reach = \(VinylGrooves.reach);
        constant int radii = \(VinylGrooves.radii), columns = \(VinylGrooves.columns);

        static float hash(float2 p) {
            uint2 q = uint2(int2(p)) * uint2(1597334673u, 3812015801u);
            uint n = (q.x ^ q.y) * 1597334673u;
            n ^= n >> 15;
            return float(n * 2246822519u >> 8) / 16777216.0;
        }
        // Even noise around the record: `cells` parts in each turn, a new row for each `row`.
        static float around(float turn, float row, float cells) {
            float x = turn * cells, a = floor(x), f = x - a;
            f = f * f * (3 - 2 * f);
            return mix(hash(float2(fmod(a, cells), row)), hash(float2(fmod(a + 1, cells), row)), f);
        }
        static float ring(float r, float width, float seed) {
            float x = r / width, a = floor(x), f = x - a;
            return mix(hash(float2(a, seed)), hash(float2(a + 1, seed)), f * f * (3 - 2 * f));
        }
        static float4 profileAt(texture2d<float> profile, float r) {
            float x = clamp(r / reach, 0.0, 1.0) * float(radii - 1);
            int a = min(int(x), radii - 2);
            return mix(profile.read(uint2(a, 0)), profile.read(uint2(a + 1, 0)), x - float(a));
        }
        static float bell(float x, float width) { return exp(-0.5 * x * x / (width * width)); }

        // The groove of the lead-in, the gaps and the runout is wide enough to be seen as a line.
        static float line(float phase, float turn, float perPixel) {
            float x = abs(fract(phase - turn + 0.5) - 0.5);
            return perPixel > 0.6 ? 0 : 1 - smoothstep(perPixel * 0.35, perPixel * 1.35, x);
        }

        fragment float4 vinylSurface(
            Corner in [[stage_in]], constant Scene &scene [[buffer(0)]],
            texture2d<float> profile [[texture(0)]], texture2d<float> levels [[texture(1)]],
            texture2d<float> paper [[texture(2)]]
        ) {
            constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
            float2 p = (in.position.xy - scene.size / 2) * float2(1, -1) * scene.scale;
            float r = length(p), pixel = scene.scale;
            float cover = clamp((edge - r) / pixel + 0.5, 0.0, 1.0);
            if (cover <= 0) return 0;

            float2 out2 = r > 0.001 ? p / r : float2(1, 0);
            float3 outward = float3(out2, 0), along = float3(-out2.y, out2.x, 0), up = float3(0, 0, 1);
            float turn = fract((atan2(p.y, p.x) - scene.rotation) / (2 * M_PI_F));

            float high = scene.lightAngle.y;
            float2 from = float2(cos(scene.lightAngle.x), sin(scene.lightAngle.x));
            float3 lamp = float3(from * cos(high), sin(high)) * 460;
            float3 way = lamp - float3(p, 0);
            float3 light = normalize(way);
            float strength = min(460 * 460 / dot(way, way), 2.2);
            float3 half3 = normalize(light + up);
            float ht = dot(half3, along), hr = dot(half3, outward), hn = half3.z;
            // The side that faces the lamp is brighter than the streak opposite.
            float facing = mix(0.30, 1.0, smoothstep(-0.25, 0.35, dot(float2(out2), from)));

            float3 warm = float3(1.0, 0.965, 0.91), cool = float3(0.86, 0.93, 1.0);
            float3 colour;

            if (r < labelEdge) {
                float2 q = float2(cos(turn * 2 * M_PI_F), sin(turn * 2 * M_PI_F)) * r / labelEdge;
                float3 print = paper.sample(smooth, float2(0.5 + q.x / 2, 0.5 - q.y / 2)).rgb;
                float grain = 0.97 + 0.06 * hash(floor(q * 420) + 900);
                float lit = 0.44 + 0.66 * mix(0.45, 1.0, light.z) * strength * mix(0.8, 1.1, facing);
                float fold = 1 - 0.28 * bell(r - labelEdge * 0.965, 0.35);
                float rim = smoothstep(labelEdge - 1.6, labelEdge, r);
                colour = print * grain * lit * fold * (1 - 0.55 * rim) * mix(float3(1), warm, 0.6);
                colour += warm * 0.018 * strength * bell(ht, 0.30) * facing;
                float inside = clamp((hole - r) / pixel + 0.5, 0.0, 1.0);
                colour *= 1 - 0.5 * bell(r - hole, 0.5);
                colour = mix(colour, float3(0.002), inside);
            } else {
                // Several grooves can share one pixel.
                float loud = 0, sideways = 0, rough = 0, fine = 0, smoothness = 0, soft = 0;
                const int taps = 4;
                // While it turns, the eye sees a stretch of the groove and no fine detail.
                float sharp = 1 - smoothstep(0.0004, 0.004, scene.blur);
                for (int i = 0; i < taps; i++) {
                    float4 at = profileAt(profile, r + (float(i) - 1.5) * pixel / float(taps));
                    float row = clamp(floor(at.x - turn), 0.0, scene.rows - 1);
                    float isMusic = 1 - at.y;
                    smoothness += at.y;
                    if (isMusic <= 0) continue;
                    float2 both = levels.sample(
                        smooth, float2((turn * columns + 0.5) / (columns + 1), (row + 0.5) / scene.rows)).rg;
                    float level = (both.x + both.y) / 2;
                    loud += level * isMusic;
                    soft += at.w * isMusic;
                    sideways += (both.x - both.y) * isMusic;
                    float detail = sharp > 0 ? mix(0.5, around(turn, row, 720), sharp) : 0.5;
                    rough += (detail + around(turn, row + 7000, 90) - 1) * isMusic;
                    fine += (hash(float2(row, 41)) - 0.5) * isMusic;
                }
                loud /= taps; sideways /= taps; rough /= taps; fine /= taps; smoothness /= taps;
                soft /= taps;
                float music = 1 - smoothness;

                // Bands: neighbouring turns are cut alike.
                float bands = (ring(r, 0.22, 3) - 0.5) * 0.5 + (ring(r, 0.8, 5) - 0.5) * 0.35
                    + (ring(r, 3.1, 9) - 0.5) * 0.25;
                float swing = loud - soft;

                // Loud music bends the groove more, so its streak is wider, duller and more ragged.
                float width = mix(0.020, 0.022 + 0.060 * loud * loud, music);
                float bend = music * loud * (rough * 0.060 + sideways * 0.10 + swing * 0.05);
                float wall = 0.55 * bell(hr, 0.24) + bell(abs(hr) - 0.52, 0.30);
                float streak = bell(ht + bend, width) * wall;
                float veil = bell(ht + bend * 0.6, width * 3.4) * wall;
                float gloss = mix(0.30, 1.25 - 0.62 * loud, music) * (1 + bands + fine * 0.7);
                float3 shine = warm * (streak * 0.40 * gloss + veil * 0.016 * (0.6 + loud))
                    * strength * facing;

                // Polished vinyl between the grooves mirrors the lamp itself.
                shine += warm * bell(1 - hn, 0.006) * mix(0.5, 0.08, music) * strength;

                // Light from everywhere keeps the grooves visible outside the streaks (VIN-005).
                float relief = 1 + (bands * 1.2 + fine * 0.8 + swing * 1.6 + rough * 0.35) * music;
                float3 ambient = cool * mix(0.0012, 0.0019 + 0.0021 * loud, music) * max(relief, 0.2);
                // Here and there a turn catches some light far from the streak.
                float catching = smoothstep(0.80, 1.0, ring(r, 0.35, 17)) * music;
                shine += warm * catching * (0.010 * bell(ht, 0.22) + 0.0022) * (0.5 + loud) * strength;

                float4 here = profileAt(profile, r), next = profileAt(profile, r + pixel);
                float cut = line(here.z, turn, abs(next.z - here.z)) * smoothstep(0.6, 1.0, smoothness)
                    * (1 - smoothstep(lip - 0.5, lip, r));
                ambient += cool * 0.0035 * cut;
                shine += warm * cut * 0.30 * bell(ht, 0.10) * wall * strength * facing;

                // The raised edge.
                float bevel = smoothstep(lip - 0.2, lip + 0.3, r);
                float round = clamp((r - lip) / (edge - lip), 0.0, 1.0);
                float3 tilted = normalize(up + outward * mix(-0.2, 1.3, round));
                shine = mix(shine, warm * strength * 0.55 * pow(max(dot(tilted, half3), 0.0), 42.0), bevel);
                ambient += cool * 0.012 * bell(r - (edge - 0.45), 0.28);

                // The step down to the label.
                ambient *= 1 - 0.65 * bell(r - labelEdge, 0.8);
                colour = ambient + shine;
            }
            colour = colour * (1 + colour / 4) / (1 + colour * 0.75);
            colour += (hash(in.position.xy) - 0.5) / 255 * 0.12;
            return float4(max(colour, 0.0) * cover, cover);
        }
        """
}
