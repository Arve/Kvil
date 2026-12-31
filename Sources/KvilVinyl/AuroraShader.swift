/// Compiled when it is needed, like the record.
enum AuroraShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float4 size;   // pixels, and half the picture where the shortest side is 1
            float4 light;  // level, red, drift, part of a step
            float4 shape;  // bass, sharpness, movement
            float4 stars;  // seconds, and how far the sky has turned (cosine and sine)
        };
        constant int history = \(AuroraSky.history);
        constant float stepRate = \(AuroraSky.rate);
        /// The curtains seen from above, with the viewer in the middle. 1 is about 100 km.
        constant float2 ground = float2(21, 12);
        /// How much of the sky is seen: 50 degrees from the middle to the nearest side.
        constant float wide = 1.2;
        /// The light follows the magnetic field, which is not quite upright. All rays seem to come from there.
        constant float2 lean = float2(0.10, -0.24);

        static float hash(int2 p) {
            uint2 q = uint2(p) * uint2(1597334673u, 3812015801u);
            uint n = (q.x ^ q.y) * 1597334673u;
            n ^= n >> 15; n *= 2246822519u; n ^= n >> 13;
            return float(n >> 8) / 16777216.0;
        }
        static float noise(float2 at) {
            int2 low = int2(floor(at));
            float2 part = at - float2(low);
            part = part * part * part * (part * (part * 6 - 15) + 10);
            return mix(
                mix(hash(low), hash(low + int2(1, 0)), part.x),
                mix(hash(low + int2(0, 1)), hash(low + int2(1, 1)), part.x), part.y);
        }

        struct Plain { float4 position [[position]]; float2 at; };
        vertex Plain auroraCorner(uint id [[vertex_id]]) {
            float2 at = float2((id << 1) & 2, id & 2);
            return { float4(at * 2 - 1, 0, 1), float2(at.x, 1 - at.y) };
        }

        // MARK: From above

        fragment float4 auroraCurtains(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], constant float2 *pulses [[buffer(1)]]
        ) {
            float2 at = (in.at - 0.5) * ground;
            float level = scene.light.x, drift = scene.light.z;
            float bass = scene.shape.x, sharp = scene.shape.y;

            // A strong sound starts in the middle and runs outwards, each side with its own channel.
            float delay = length(at * float2(1, 0.5)) * 0.55 * stepRate;
            float place = clamp(float(history - 2) + scene.light.w - delay, 0.0, float(history - 1) - 0.001);
            int step = int(place);
            float2 pulse = mix(pulses[step], pulses[step + 1], place - float(step));
            float side = smoothstep(-0.9, 0.9, at.x);
            float ripple = mix(pulse.x, pulse.y, side) * smoothstep(float(history) - 1, float(history) * 0.7, delay);

            // Folds: large slow ones from the bass, and smaller ones on them.
            float2 q = at;
            float large = mix(0.7, 1.35, bass);
            q.y += (noise(float2(at.x * 0.30 + drift * 0.07, drift * 0.10)) - 0.5) * 3.0 * large;
            q.x += (noise(float2(at.y * 0.9 + 40, at.x * 0.45 - drift * 0.11)) - 0.5) * 2.0;
            q.y += (noise(float2(q.x * 1.05 - drift * 0.15, at.y * 0.6 + drift * 0.08 + 9)) - 0.5) * 1.5;
            q.y += (noise(float2(q.x * 3.1 + drift * 0.24, at.y * 1.2 + 70)) - 0.5) * (0.22 + 0.35 * ripple);

            float light = 0, high = 0;
            // The one to the north is always there. The others come overhead and past it as the music grows.
            const float4 places = float4(-2.1, -0.35, 1.5, -3.9), needs = float4(-0.5, 0.20, 0.45, 0.62);
            for (int i = 0; i < 4; i++) {
                float far = q.y - places[i];
                float there = smoothstep(needs[i], needs[i] + 0.30, level);
                if (there <= 0) { continue; }
                // Sharp on one side, and soft on the other.
                float width = mix(0.085, 0.045, sharp) * (far < 0 ? 3.0 : 1.0);
                float sheet = exp(-abs(far) / width);
                // Rays along the curtain.
                float along = q.x * mix(5.0, 11.0, sharp) + float(i) * 37;
                float rays = noise(float2(along + drift * 0.5, drift * 0.45 + float(i) * 11))
                    * 0.65 + noise(float2(along * 2.7 - drift * 0.7, drift * 0.6 + 5)) * 0.35;
                rays = mix(0.55, smoothstep(0.18, 0.85, rays) * 1.25, 0.35 + 0.6 * sharp);
                // Some parts are nearly dark, and they move.
                float patch = smoothstep(0.22, 0.75, noise(float2(q.x * 0.33 - drift * 0.17 + float(i) * 19, drift * 0.11 + float(i) * 7)));
                float strength = sheet * there * (0.18 + 0.82 * patch) * (0.55 + 1.3 * ripple);
                light += strength * rays;
                high += strength * (0.5 + 0.5 * rays);
            }
            // Nothing ends at an edge that can be seen.
            float2 rim = smoothstep(0.5, 0.40, abs(in.at - 0.5));
            float edge = rim.x * rim.y;
            return float4(light, high, ripple, 0) * edge;
        }

        // MARK: From the ground

        static float2 look(float2 at, constant Scene &scene) {
            return float2(at.x * 2 - 1, 1 - at.y * 2) * scene.size.zw;
        }

        fragment float4 auroraLight(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> curtains [[texture(0)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_zero);
            // Straight up, with north at the top.
            float2 at = look(in.at, scene) * float2(1, -1) * wide;
            float slant = length(float3(at, 1));
            const int steps = 64;
            float shift = hash(int2(in.position.xy));
            float level = scene.light.x, red = scene.light.y, moves = scene.shape.z;
            float3 low = mix(float3(0.03, 1.0, 0.30), float3(0.03, 0.85, 0.58), moves * noise(float2(at.x * 1.5, scene.light.z * 0.1)));
            float3 far_red = mix(float3(0.70, 0.02, 0.10), float3(0.42, 0.04, 0.72), moves);
            float3 colour = 0;
            for (int i = 0; i < steps; i++) {
                float part = (float(i) + shift) / steps;
                // Closer together near the lower edge, where the light changes fastest.
                float high = part * part;
                float2 place = (at * (1 + high * 2.3) - lean * high * 2.3) / ground + 0.5;
                float3 found = curtains.sample(soft, place).rgb;
                float weight = 2 * part / steps * slant * 3.2;
                float reach = mix(3.0, 6.5, 1 - level);
                float green = smoothstep(0.0, 0.035, high) * exp(-high * reach);
                float rose = smoothstep(0.045, 0.0, abs(high - 0.012) - 0.01) * smoothstep(0.35, 1.0, level + found.z * 0.5);
                float top = smoothstep(0.16, 0.5, high) * exp(-max(high - 0.5, 0.0) * 3.0);
                colour += weight * (
                    found.r * green * low
                    + found.r * rose * float3(0.80, 0.04, 0.55) * 0.55
                    + found.g * top * red * far_red * 0.62);
            }
            return float4(colour * (1.5 + 0.6 * level), 1);
        }

        // MARK: The picture

        static float4 finished(float3 colour, float2 pixel) {
            colour = 1 - exp(-colour * 1.25);
            float grain = (hash(int2(pixel) + 13) - 0.5) / 255;
            return float4(max(colour + grain * (0.15 + sqrt(colour)), 0.0), 1);
        }

        /// Stars in a grid that nobody sees. The air makes them twinkle, and splits the light of the bright ones.
        static float3 stars(float2 sky, float scale, float share, float strength, float large, float pixel, constant Scene &scene) {
            float2 field = sky * scale;
            int2 cell = int2(floor(field)) + 4000;
            float chance = hash(cell);
            if (chance > share) { return 0; }
            float rank = chance / share;  // Few are bright.
            float bright = 0.07 + 0.93 * pow(1 - rank, 7.5);
            float2 inside = fract(field) - 0.5 - (float2(hash(cell + 71), hash(cell + 137)) - 0.5) * 0.55;
            float far = length(inside) / scale;

            float time = scene.stars.x, own = hash(cell + 211) * 6.28318, pace = 0.7 + 0.8 * hash(cell + 17);
            float3 split = float3(0.0, 0.35, 0.7) * (0.3 + bright);
            float3 wave = 0.50 * sin(time * 7.1 * pace + own + split) + 0.32 * sin(time * 12.7 * pace + own * 3 + split * 1.7)
                + 0.26 * sin(time * 19.3 * pace + own * 7 + split * 2.3);
            float3 twinkle = max(1 + wave * 0.85, 0.08);
            // Now and then one sparkles.
            float spark = pow(saturate(0.5 + 0.5 * sin(time * 1.3 * pace + own * 5)), 24.0) * (0.5 + 0.5 * wave.y);
            twinkle += spark * 2.2;

            float size = pixel * (0.75 + 0.9 * bright);
            float core = exp(-far * far / (size * size));
            float halo = exp(-far / (size * 2.2)) * 0.20 * smoothstep(0.35, 1.0, bright) * large;
            // Fine rays, only while it sparkles.
            float2 cross = abs(inside) / scale;
            float rays = (exp(-cross.x / (pixel * 0.5) - cross.y / (pixel * 5)) + exp(-cross.y / (pixel * 0.5) - cross.x / (pixel * 5)))
                * spark * smoothstep(0.3, 1.0, bright) * large * 0.6;
            float warm = hash(cell + 9);
            float3 tint = warm < 0.7 ? mix(float3(0.62, 0.76, 1.0), float3(1), warm / 0.7) : mix(float3(1), float3(1.0, 0.72, 0.48), (warm - 0.7) / 0.3);
            // Nothing is cut off at the side of the grid.
            float2 rim = smoothstep(0.5, 0.42, abs(fract(field) - 0.5));
            return tint * twinkle * (core + halo + rays) * bright * strength * rim.x * rim.y;
        }

        fragment float4 auroraPicture(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> light [[texture(0)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_edge);
            float2 at = look(in.at, scene);
            // Four places around the pixel, which evens out the grain.
            float2 near = 0.75 / float2(light.get_width(), light.get_height());
            float3 glow = (light.sample(soft, in.at + near).rgb + light.sample(soft, in.at - near).rgb
                + light.sample(soft, in.at + near * float2(1, -1)).rgb + light.sample(soft, in.at + near * float2(-1, 1)).rgb) / 4;
            // The sky turns around the pole, which is a third of the way down from the middle of it.
            float2 pole = float2(0.0, 0.48), from = at - pole;
            float2 sky = float2(dot(from, float2(scene.stars.y, scene.stars.z)), dot(from, float2(-scene.stars.z, scene.stars.y)));
            // The Milky Way.
            float across = dot(sky, float2(0.80, -0.60)) + 0.42 + (noise(sky * 1.7) - 0.5) * 0.30;
            float band = exp(-across * across * 9) * (0.35 + 0.65 * noise(sky * 4.3 + 7)) * smoothstep(0.10, 0.75, noise(sky * 6.1 + 40) * 0.6 + abs(across) * 2.0 + 0.12);
            float3 colour = mix(float3(0.0010, 0.0018, 0.0056), float3(0.0024, 0.0050, 0.0095), smoothstep(0.4, 2.0, length(at)));
            colour += band * float3(0.0085, 0.0080, 0.0110);

            float pixel = 2 / min(scene.size.x, scene.size.y);
            pixel = max(pixel, 0.0011);
            float3 points = stars(sky, 7, 0.60, 1.7, 1, pixel, scene) + stars(sky + 3.1, 21, 0.45, 0.75, 0, pixel * 0.9, scene)
                + stars(sky + 7.7, 62, 0.20 + 0.6 * saturate(band), 0.45, 0, pixel * 0.75, scene);
            colour += points / (1 + 3.5 * dot(glow, float3(0.3, 0.6, 0.1))) + glow;
            return finished(colour, in.position.xy);
        }
        """
}
