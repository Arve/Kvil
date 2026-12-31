/// Compiled when it is needed, like the record.
enum AuroraShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float4 size;   // pixels, and half the picture where the shortest side is 1
            float4 light;  // level, red, drift, part of a step
            float4 shape;  // bass, sharpness, movement
            float4 stars;  // the clock, and how far the sky has turned (cosine and sine)
        };
        constant int history = \(AuroraSky.history);
        constant float stepRate = \(AuroraSky.rate);
        /// The curtains seen from above: this wide, and this far away. 1 is about 100 km.
        constant float2 ground = float2(26, 9);
        /// The horizon is this far below the picture.
        constant float below = 0.14;
        /// Where the sky turns around, 62 degrees up in the north.
        constant float3 pole = float3(0, 0.8829, 0.4695);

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
                float strength = sheet * there * (0.18 + 0.82 * patch) * (0.55 + 1.1 * ripple);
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
            float up = (at.y + scene.size.w + below) * 0.95;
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

        static float4 finished(float3 colour, float2 pixel) {
            colour = 1 - exp(-colour * 1.25);
            float grain = (hash(int2(pixel) + 13) - 0.5) / 255;
            return float4(max(colour + grain * (0.15 + sqrt(colour)), 0.0), 1);
        }

        fragment float4 auroraPicture(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> light [[texture(0)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_edge);
            float2 at = look(in.at, scene);
            float up = at.y + scene.size.w + below;
            // Four places around the pixel, which evens out the grain.
            float2 near = 0.75 / float2(light.get_width(), light.get_height());
            float3 glow = (light.sample(soft, in.at + near).rgb + light.sample(soft, in.at - near).rgb
                + light.sample(soft, in.at + near * float2(1, -1)).rgb + light.sample(soft, in.at + near * float2(-1, 1)).rgb) / 4;
            float3 colour = mix(float3(0.0026, 0.0062, 0.0110), float3(0.0009, 0.0016, 0.0052), smoothstep(0.0, 1.0, up));

            // Where this is among the stars, seen from the pole. Circles stay circles.
            float3 ray = normalize(float3(at.x, up, 1.05));
            float3 east = float3(1, 0, 0), top = cross(pole, east);
            float2 flat = float2(dot(ray, east), dot(ray, top)) * 2 / (1 + dot(ray, pole));
            float2 sky = float2(dot(flat, scene.stars.yz), dot(flat, float2(-scene.stars.z, scene.stars.y)));
            float2 right = dfdx(sky), down = dfdy(sky);
            float area = right.x * down.y - right.y * down.x;
            float pixel = 2 / min(scene.size.x, scene.size.y);

            // Stars, which the light drowns.
            const float grid = 47;
            float2 field = sky * grid;
            int2 cell = int2(floor(field)) + 500;
            float chance = hash(cell);
            if (chance > 0.90) {
                float2 inside = fract(field) - 0.5 - (float2(hash(cell + 71), hash(cell + 137)) - 0.5) * 0.7;
                float bright = pow((chance - 0.90) / 0.10, 5.0);
                // Measured on the display, so that they are round everywhere.
                float2 off = inside / grid;
                float far = length(float2(off.x * down.y - off.y * down.x, off.y * right.x - off.x * right.y) / area) * pixel;
                float star = smoothstep(max(pixel, 0.00103) * (1.1 + bright), 0.0, far) * (0.10 + 0.95 * bright);
                float3 tint = mix(float3(0.70, 0.82, 1.0), float3(1.0, 0.86, 0.70), hash(cell + 9));
                // The air makes them twinkle, most where the light comes a long way through it.
                float own = hash(cell + 211) * 6.28318, pace = 0.7 + 0.6 * hash(cell + 17), time = scene.stars.x * pace;
                float wave = 0.5 * sin(time * 5.3 + own) + 0.3 * sin(time * 8.9 + own * 3) + 0.2 * sin(time * 14.1 + own * 7);
                star *= 1 + mix(0.55, 0.22, saturate(ray.y * 1.3)) * wave;
                colour += star * tint * smoothstep(0.02, 0.5, up) / (1 + 5 * dot(glow, float3(0.3, 0.6, 0.1)));
            }
            colour += glow;
            return finished(colour, in.position.xy);
        }
        """
}
