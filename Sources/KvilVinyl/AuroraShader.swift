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
            float4 pole;   // the latitude (cosine and sine)
        };
        constant int history = \(AuroraSky.history);
        constant float stepRate = \(AuroraSky.rate);
        /// The curtains seen from above: this wide, and this far away. 1 is about 100 km.
        constant float2 ground = float2(26, 9);
        /// The horizon is this far below the picture.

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
            float wide = mix(0.89, 1.79, bass);
            q.y += (noise(float2(at.x * 0.23 + drift * 0.10, drift * 0.13)) - 0.5) * 2.6 * wide;
            q.x += (noise(float2(at.y * 0.8 + 40, at.x * 0.35 - drift * 0.16)) - 0.5) * 2.62;
            q.y += (noise(float2(q.x * 0.9 - drift * 0.22, at.y * 0.45 + drift * 0.10 + 9)) - 0.5) * 1.79;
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
                float along = q.x * mix(4.4, 9.8, sharp) + float(i) * 37;
                float rays = noise(float2(along + drift * 0.5, drift * 0.45 + float(i) * 11))
                    * 0.65 + noise(float2(along * 2.7 - drift * 0.7, drift * 0.6 + 5)) * 0.35;
                rays = mix(0.55, smoothstep(0.18, 0.85, rays) * 1.25, 0.155 + 0.265 * sharp);
                // Some parts are nearly dark, and they move.
                float patch = smoothstep(0.22, 0.75, noise(float2(q.x * 0.33 - drift * 0.17 + float(i) * 19, drift * 0.11 + float(i) * 7)));
                float strength = sheet * there * (0.18 + 0.82 * patch) * (0.55 + 0.9 * ripple);
                light += strength * rays;
                high += strength * (0.5 + 0.5 * rays);
            }
            // Nothing ends at an edge that can be seen.
            float edge = smoothstep(0.0, 0.08, in.at.x) * smoothstep(1.0, 0.92, in.at.x) * smoothstep(1.0, 0.8, in.at.y)
                * smoothstep(0.0, 0.03, in.at.y);
            return float4(light, high, ripple, 0) * edge;
        }

        // MARK: From the ground

        /// How near the picture is, and how far the horizon is below it. With these, a wide picture shows
        /// what is between 8 and 64 degrees up.
        constant float near = 1.809, below = 0.2605;

        /// East, up and north of a place in the picture. A stereographic projection from the horizon in the
        /// north keeps the shape of a constellation wherever it is. An ordinary lens would stretch it near
        /// the edges.
        static float3 look(float2 at, constant Scene &scene) {
            float2 place = float2(at.x * 2 - 1, 1 - at.y * 2) * scene.size.zw;
            place = float2(place.x, place.y + scene.size.w + below) / (2 * near);
            float from = dot(place, place);
            return float3(2 * place, 1 - from) / (1 + from);
        }
        static float2 seen(float3 ray, constant Scene &scene) {
            return ray.xy / (1 + ray.z) * 2 * near - float2(0, scene.size.w + below);
        }

        fragment float4 auroraLight(
            Plain in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> curtains [[texture(0)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_zero);
            float3 ray = look(in.at, scene);
            float up = max(ray.y, 0.001);
            const int steps = 64;
            float shift = hash(int2(in.position.xy));
            float level = scene.light.x, red = scene.light.y, moves = scene.shape.z;
            float3 low = mix(float3(0.03, 1.0, 0.30), float3(0.03, 0.85, 0.58), moves * noise(float2(ray.x * 1.5, scene.light.z * 0.1)));
            float3 far_red = mix(float3(0.70, 0.02, 0.10), float3(0.42, 0.04, 0.72), moves);
            float3 colour = 0;
            for (int i = 0; i < steps; i++) {
                float part = (float(i) + shift) / steps;
                // Closer together near the lower edge, where the light changes fastest.
                float high = part * part;
                float along = (1 + high * 2.3) / up, distance = ray.z * along;
                float2 place = float2(ray.x * along / ground.x + 0.5, distance / ground.y);
                if (place.y > 1) { break; }
                float3 found = curtains.sample(soft, place).rgb;
                float weight = 2 * part / steps / up;
                float reach = mix(3.3, 7.1, 1 - level);
                float green = smoothstep(0.0, 0.035, high) * exp(-high * reach);
                float rose = smoothstep(0.045, 0.0, abs(high - 0.012) - 0.01) * smoothstep(0.35, 1.0, level + found.z * 0.5);
                float top = smoothstep(0.146, 0.4575, high) * exp(-max(high - 0.4575, 0.0) * 3.3);
                float air = exp(-distance * 0.13);
                colour += air * weight * (
                    found.r * green * low
                    + found.r * rose * float3(0.80, 0.04, 0.55) * 0.55
                    + found.g * top * red * far_red * 0.62);
            }
            return float4(colour * (3.35 + 1.73 * level), 1);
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
            float up = look(in.at, scene).y;
            // Four places around the pixel, which evens out the grain.
            float2 beside = 0.75 / float2(light.get_width(), light.get_height());
            float3 glow = (light.sample(soft, in.at + beside).rgb + light.sample(soft, in.at - beside).rgb
                + light.sample(soft, in.at + beside * float2(1, -1)).rgb + light.sample(soft, in.at + beside * float2(-1, 1)).rgb) / 4;
            float3 colour = mix(float3(0.00066, 0.00156, 0.00277), float3(0.00023, 0.00040, 0.00131), smoothstep(0.0, 0.69, up));

            colour += glow;
            return finished(colour, in.position.xy);
        }

        // MARK: Real stars

        struct Star { float4 place; float4 more; };  // direction and magnitude; colour, and two random numbers
        struct Point { float4 position [[position]]; float2 inside; float3 colour [[flat]]; };

        vertex Point auroraStar(
            uint corner [[vertex_id]], uint number [[instance_id]], constant Scene &scene [[buffer(0)]],
            constant Star *stars [[buffer(2)]], texture2d<float> light [[texture(0)]]
        ) {
            constexpr sampler soft(filter::linear, address::clamp_to_edge);
            constant Star &star = stars[number];
            Point out = { float4(2, 2, 2, 1), float2(0), float3(0) };
            // The sky turns around the pole, which is as far up as the latitude says.
            float3 e = star.place.xyz;
            float south = e.x * scene.stars.y + e.y * scene.stars.z, east = e.y * scene.stars.y - e.x * scene.stars.z;
            float north = e.z * scene.pole.x - south * scene.pole.y, up = e.z * scene.pole.y + south * scene.pole.x;
            if (north < -0.9 || up < 0.001) { return out; }
            float2 at = seen(float3(east, up, north), scene);
            if (any(abs(at) > scene.size.zw + 0.02)) { return out; }
            // How much air the light comes through (Kasten and Young).
            float air = 1 / (up + 0.50572 * pow(asin(min(up, 1.0)) * 57.29578 + 6.07995, -1.6364));
            float magnitude = star.place.w + 0.2 * (air - 1);
            float there = saturate((6.5 - magnitude) / 0.7);
            if (there <= 0) { return out; }
            float flux = 2.92 * exp10(-0.224 * (magnitude - 1.5));

            float pixel = 2 / min(scene.size.x, scene.size.y);
            float radius = 0.00192 * (1 + 0.34 * max(0.0, log2(max(flux, 0.0001)) + 2));
            // A star cannot be smaller than a pixel, so it gets fainter instead.
            float drawn = max(radius, pixel * 1.1);
            float peak = min(flux, 1.4) * min(1.0, radius * radius / (drawn * drawn));
            float2 middle = at / scene.size.zw;
            float3 glow = light.sample(soft, float2(middle.x, -middle.y) * 0.5 + 0.5, level(0)).rgb;
            peak *= there / (1 + 5 * dot(glow, float3(0.3, 0.6, 0.1)));
            float own = star.more.y * 6.28318, time = scene.stars.x * (0.7 + 0.6 * star.more.z);
            float wave = 0.5 * sin(time * 5.3 + own) + 0.3 * sin(time * 8.9 + own * 3) + 0.2 * sin(time * 14.1 + own * 7);
            peak *= max(0.0, 1 + mix(1.1, 0.44, saturate(up * 1.3)) * wave);
            // From blue to orange.
            float warm = star.more.x - 0.35;
            float3 tint = warm > 0 ? float3(1, 1 - 0.16 * warm, 1 - 0.42 * warm) : float3(1 + 0.45 * warm, 1 + 0.2 * warm, 1);
            out.colour = tint * peak;
            out.inside = float2(corner & 1, corner >> 1) * 2 - 1;
            out.position = float4((at + out.inside * drawn) / scene.size.zw, 0, 1);
            return out;
        }
        fragment float4 auroraPoint(Point in [[stage_in]]) {
            return float4(in.colour * smoothstep(1.0, 0.0, length(in.inside)), 0);
        }
        """
}
