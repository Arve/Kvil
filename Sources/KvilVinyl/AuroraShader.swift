/// Compiled when it is needed, like the record.
enum AuroraShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float4 size;   // pixels, and half the picture where the shortest side is 1
            float4 light;  // level, red, drift, part of a step
            float4 shape;  // bass, sharpness, movement
        };
        constant int history = \(AuroraSky.history);
        constant float stepRate = \(AuroraSky.rate);
        /// The curtains seen from above: this wide, and this far away. 1 is about 100 km.
        constant float2 ground = float2(26, 9);
        /// Where the horizon is, from -1 to 1.
        constant float horizon = -0.70;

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
            float2 at = float2((in.at.x - 0.5) * ground.x, in.at.y * ground.y);
            float level = scene.light.x, drift = scene.light.z;
            float bass = scene.shape.x, sharp = scene.shape.y;

            // A strong sound starts in the middle and runs outwards, each side with its own channel.
            float delay = (abs(at.x) * 0.42 + at.y * 0.06) * stepRate;
            float place = clamp(float(history - 2) + scene.light.w - delay, 0.0, float(history - 1) - 0.001);
            int step = int(place);
            float2 pulse = mix(pulses[step], pulses[step + 1], place - float(step));
            float side = smoothstep(-0.9, 0.9, at.x);
            float ripple = mix(pulse.x, pulse.y, side) * smoothstep(float(history) - 1, float(history) * 0.7, delay);

            // Folds: large slow ones from the bass, and smaller ones on them.
            float2 q = at;
            float wide = mix(0.75, 1.5, bass);
            q.y += (noise(float2(at.x * 0.23 + drift * 0.10, drift * 0.13)) - 0.5) * 2.6 * wide;
            q.x += (noise(float2(at.y * 0.8 + 40, at.x * 0.35 - drift * 0.16)) - 0.5) * 2.2;
            q.y += (noise(float2(q.x * 0.9 - drift * 0.22, at.y * 0.45 + drift * 0.10 + 9)) - 0.5) * 1.5;
            q.y += (noise(float2(q.x * 2.7 + drift * 0.35, at.y * 0.9 + 70)) - 0.5) * (0.28 + 0.4 * ripple);

            float light = 0, high = 0;
            // The furthest is always there. The others come closer as the music grows.
            const float4 places = float4(5.6, 3.7, 2.4, 1.5), needs = float4(-0.5, 0.22, 0.45, 0.68);
            for (int i = 0; i < 4; i++) {
                float far = q.y - places[i];
                float there = smoothstep(needs[i], needs[i] + 0.30, level);
                if (there <= 0) { continue; }
                // Sharp towards the viewer, and soft behind.
                float width = mix(0.10, 0.055, sharp) * (far > 0 ? 3.2 : 1.0);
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
            float edge = smoothstep(0.0, 0.08, in.at.x) * smoothstep(1.0, 0.92, in.at.x) * smoothstep(1.0, 0.8, in.at.y);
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
            float2 at = look(in.at, scene);
            float up = (at.y - horizon) * 0.95;
            if (up < 0.02) { return float4(0); }
            float3 ray = float3(at.x * 0.95, up, 1);
            float slant = length(ray);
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
                float distance = (1 + high * 2.3) / up;
                float2 place = float2(ray.x * distance / ground.x + 0.5, distance / ground.y);
                if (place.y > 1) { break; }
                float3 found = curtains.sample(soft, place).rgb;
                float weight = 2 * part / steps * slant / up;
                float reach = mix(3.0, 6.5, 1 - level);
                float green = smoothstep(0.0, 0.035, high) * exp(-high * reach);
                float rose = smoothstep(0.045, 0.0, abs(high - 0.012) - 0.01) * smoothstep(0.35, 1.0, level + found.z * 0.5);
                float top = smoothstep(0.16, 0.5, high) * exp(-max(high - 0.5, 0.0) * 3.0);
                float air = exp(-distance * 0.13);
                colour += air * weight * (
                    found.r * green * low
                    + found.r * rose * float3(0.80, 0.04, 0.55) * 0.55
                    + found.g * top * red * far_red * 0.62);
            }
            return float4(colour * (2.9 + 1.5 * level), 1);
        }

        // MARK: The picture

        static float ridge(float x, float scale, float seed) {
            float sum = 0, size = 0.5;
            for (int i = 0; i < 6; i++) {
                float value = noise(float2(x * scale, seed + float(i) * 17));
                sum += (1 - abs(value * 2 - 1)) * size;
                scale *= 2.03; size *= 0.48;
            }
            return sum;
        }

        /// How high each row of mountains is, from the left to the right. Drawn once for each size.
        fragment float4 auroraRidges(Plain in [[stage_in]], constant Scene &scene [[buffer(0)]]) {
            float x = look(in.at, scene).x + 20;
            float3 top = float3(ridge(x, 1.53, 3), ridge(x, 1.05, 41), ridge(x, 0.71, 83)) - 0.28;
            top = horizon + float3(0.045, -0.05, -0.15) + float3(0.32, 0.25, 0.20) * top;
            return float4(min(top, horizon + 0.28), 1);
        }

        static float4 finished(float3 colour, float2 pixel) {
            colour = 1 - exp(-colour * 1.25);
            float grain = (hash(int2(pixel) + 13) - 0.5) / 255;
            return float4(max(colour + grain * (0.15 + sqrt(colour)), 0.0), 1);
        }

        fragment float4 auroraPicture(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> light [[texture(0)]],
            texture2d<float> ridges [[texture(1)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_edge);
            float2 at = look(in.at, scene);
            float up = at.y - horizon;
            // Four places around the pixel, which evens out the grain.
            float2 near = 0.75 / float2(light.get_width(), light.get_height());
            float3 glow = (light.sample(soft, in.at + near).rgb + light.sample(soft, in.at - near).rgb
                + light.sample(soft, in.at + near * float2(1, -1)).rgb + light.sample(soft, in.at + near * float2(-1, 1)).rgb) / 4;
            float3 colour = mix(float3(0.0026, 0.0062, 0.0110), float3(0.0009, 0.0016, 0.0052), smoothstep(0.0, 1.0, up));

            // Stars, which the light drowns.
            float2 field = at * 34;
            int2 cell = int2(floor(field)) + 500;
            float chance = hash(cell);
            if (chance > 0.90) {
                float2 inside = fract(field) - 0.5 - (float2(hash(cell + 71), hash(cell + 137)) - 0.5) * 0.7;
                float bright = pow((chance - 0.90) / 0.10, 5.0);
                float point = max(34 * 2 / min(scene.size.x, scene.size.y), 0.035);
                float star = smoothstep(point * (1.1 + bright), 0.0, length(inside)) * (0.10 + 0.95 * bright);
                float3 tint = mix(float3(0.70, 0.82, 1.0), float3(1.0, 0.86, 0.70), hash(cell + 9));
                colour += star * tint * smoothstep(0.02, 0.5, up) / (1 + 5 * dot(glow, float3(0.3, 0.6, 0.1)));
            }
            colour += glow;

            // What the sky above throws on the snow.
            // Nothing reaches higher than this.
            if (at.y > horizon + 0.285) { return finished(colour, in.position.xy); }
            float3 above = 0;
            float all = 0;
            for (int i = 0; i < 10; i++) {
                float2 spot = float2((float(i / 2) + 0.5) / 5, i % 2 == 0 ? 0.45 : 0.68);
                float near = exp(-(in.at.x - spot.x) * (in.at.x - spot.x) * 7);
                above += light.sample(soft, spot, metal::level(0)).rgb * near;
                all += near;
            }
            above /= all;
            float pixel = 2 / min(scene.size.x, scene.size.y);
            float3 tops = ridges.sample(soft, float2(in.at.x, 0.5)).rgb;
            for (int i = 0; i < 3; i++) {
                float down = tops[i] - at.y;
                float inside = smoothstep(-pixel, pixel, down);
                if (inside <= 0) { continue; }
                float front = 1.0 - 0.3 * float(i);
                float snow = exp(-down * 16);
                float3 rock = float3(0.0018, 0.0028, 0.0052) * front + above * (0.010 + 0.075 * snow) * front;
                // Air between the mountains.
                rock += float3(0.0012, 0.0030, 0.0046) * smoothstep(0.0, 0.25, down) * front;
                colour = mix(colour, rock, inside);
            }
            return finished(colour, in.position.xy);
        }
        """
}
