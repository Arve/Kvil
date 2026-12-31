/// Compiled when it is needed, like the record.
enum FlightShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float4x4 camera;
            float4x4 ship;
            float4 place;   // part of a row, the first row, how fast (0-1), how loud (0-1)
            float4 course;  // rows that pass during one picture, the direction, the horizon, the shortest side in pixels
            float4 view;    // half the picture, where the shortest side is 1
        };
        struct Row {
            float4 walls;  // how high the left and the right are, and how far the valley is to the side
            float4 shape;  // bass, hardness, brightness
        };
        constant int rows = \(FlightRenderer.rows), behind = \(FlightRenderer.behind);
        constant float rowLength = \(FlightLand.length), falling = \(FlightRenderer.round);
        constant int columns = \(FlightRenderer.columns), period = \(FlightRenderer.period);

        static float hash(int2 p) {
            uint2 q = uint2(p) * uint2(1597334673u, 3812015801u);
            uint n = (q.x ^ q.y) * 1597334673u;
            n ^= n >> 15; n *= 2246822519u; n ^= n >> 13;
            return float(n >> 8) / 16777216.0;
        }

        // MARK: Sky

        static float3 sky(float2 pixel, constant Scene &scene) {
            float size = scene.course.w;
            float2 at = float2(pixel.x / size * 2 - scene.view.x, scene.view.y - pixel.y / size * 2);
            float up = at.y - scene.course.z;
            float height = saturate(up / 0.9);
            float3 colour = mix(float3(0.16, 0.012, 0.13), float3(0.012, 0.006, 0.045), pow(height, 0.45));
            colour += float3(0.55, 0.05, 0.30) * exp(-abs(up) * 7);

            float2 drift = at + float2(scene.course.y * 1.3, 0);
            int2 cell = int2(floor((drift + 4) * 46));
            float chance = hash(cell);
            if (chance > 0.965) {
                float2 inside = fract((drift + 4) * 46) - 0.5
                    - (float2(hash(cell + 71), hash(cell + 137)) - 0.5) * 0.6;
                float star = smoothstep(0.16, 0.0, length(inside)) * (chance - 0.965) / 0.035;
                colour += star * height * mix(float3(0.6, 0.9, 1), float3(1, 0.7, 0.9), hash(cell + 9)) * 1.4;
            }

            float2 sun = float2(drift.x, up - 0.07);
            float far = length(sun), radius = 0.34;
            colour += float3(0.75, 0.08, 0.34) * exp(-max(far - radius, 0.0) * 7) * 0.42;
            float edge = fwidth(far) + 1e-4;
            float disc = smoothstep(edge, -edge, far - radius) * smoothstep(-0.03, -0.026, up);
            float down = (radius - sun.y) / (2 * radius);  // 0 at the top
            float band = abs(fract(down * 11) - 0.5) * 2;
            float gap = saturate((down - 0.16) * 1.5);
            float soft = fwidth(down * 11) * 2 + 1e-4;
            disc *= down < 0.16 ? 1.0 : smoothstep(gap - soft, gap + soft, band);
            float3 fire = mix(float3(1.0, 0.72, 0.16), float3(1.0, 0.07, 0.36), smoothstep(0.0, 0.55, down));
            return mix(colour, fire, disc);
        }

        struct Plain { float4 position [[position]]; };
        vertex Plain skyCorner(uint id [[vertex_id]]) {
            float2 at = float2((id << 1) & 2, id & 2);
            return { float4(at * 2 - 1, 1, 1) };
        }
        fragment float4 skyColour(Plain in [[stage_in]], constant Scene &scene [[buffer(0)]]) {
            float grain = (hash(int2(in.position.xy)) - 0.5) / 180;
            return float4(sky(in.position.xy, scene) + grain * 0.4, 1);
        }

        // MARK: Land

        static float hill(int2 at) { return hash(int2(at.x % (period / 4), at.y) + 211); }
        /// Soft hills, wider than the triangles.
        static float hills(int2 spot) {
            float2 at = float2(spot) / float2(4, 3);
            int2 low = int2(floor(at));
            float2 part = at - float2(low);
            part = part * part * (3 - 2 * part);
            return mix(
                mix(hill(low), hill(low + int2(1, 0)), part.x), mix(hill(low + int2(0, 1)), hill(low + int2(1, 1)), part.x), part.y);
        }

        static float3 ground(int row, int column, constant Scene &scene, constant Row *rows) {
            float across = float(column) / columns * 2 - 1;
            int number = int(scene.place.y) + row - behind;
            int2 spot = int2(((number % period) + period) % period, column);
            float x = across * 22 + sign(across) * pow(abs(across), 2.6) * 95 * scene.view.x;
            float far = abs(x);
            float bass = rows[row].shape.x, hard = rows[row].shape.y, bright = rows[row].shape.z;
            float high = across < 0 ? rows[row].walls.x : (across > 0 ? rows[row].walls.y : 0.0);

            // Bass brings the mountains closer and makes them broad, hard hits make them steep.
            float start = mix(5.0, 3.2, bass);
            float wall = smoothstep(start, start + mix(17.0, 5.0, hard), far);
            // Dark sounds give large, simple shapes, and bright ones many small tips.
            float rough = mix(hills(spot), hash(spot), 0.12 + 0.88 * bright);
            float slim = 1 - bass;
            float peak = pow(rough, 0.7 + 1.9 * slim) * (1 + 0.9 * slim);
            float z = (float(row - behind) - scene.place.x) * rowLength;
            // The furthest ones grow while the horizon still hides most of them.
            float y = high * 62 * wall * (0.22 + 0.95 * peak) * smoothstep(550.0, 280.0, z)
                + 0.6 * hash(spot + 31) * smoothstep(2.5, 6.0, far);
            float shake = (hash(spot + 57) - 0.5) * mix(0.5, 2.6, hard) * smoothstep(4.0, 9.0, far);
            // The world is round, so mountains rise over the horizon.
            y -= falling * max(z, 0.0) * max(z, 0.0);
            return float3(x + shake + rows[row].walls.z, y, z);
        }

        struct Land {
            float4 position [[position]];
            float3 place;
            float height;  // above the ground around it
            float2 cell;
            float3 normal [[flat]];
        };
        vertex Land landCorner(
            uint id [[vertex_id]], constant Scene &scene [[buffer(0)]], constant Row *rows [[buffer(1)]]
        ) {
            int cell = id / 6, corner = id % 6;
            int row = cell / columns, column = cell % columns;
            // Two triangles, whose shared side changes direction like a woven pattern.
            const int2 even[6] = { int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1) };
            const int2 odd[6] = { int2(0, 0), int2(1, 0), int2(0, 1), int2(1, 0), int2(1, 1), int2(0, 1) };
            bool isOdd = ((row + int(scene.place.y) + column) & 1) != 0;
            int first = corner / 3 * 3;
            float3 points[3];
            for (int i = 0; i < 3; i++) {
                int2 step = isOdd ? odd[first + i] : even[first + i];
                points[i] = ground(row + step.y, column + step.x, scene, rows);
            }
            int2 mine = isOdd ? odd[corner] : even[corner];
            Land out;
            out.place = points[corner % 3];
            out.position = scene.camera * float4(out.place, 1);
            out.cell = float2(mine);
            out.height = out.place.y + falling * max(out.place.z, 0.0) * max(out.place.z, 0.0);
            float3 normal = normalize(cross(points[1] - points[0], points[2] - points[0]));
            out.normal = normal.y < 0 ? -normal : normal;
            return out;
        }
        /// Far away the air has a colour, but nothing behind a mountain is seen through it.
        static float3 haze(float3 colour, float z) {
            return mix(colour, float3(0.20, 0.018, 0.15), smoothstep(40.0, 520.0, z) * 0.85);
        }
        fragment float4 landColour(Land in [[stage_in]], constant Scene &scene [[buffer(0)]]) {
            float3 sun = normalize(float3(0.0, 0.25, 1.0)), moon = normalize(float3(-0.5, 0.8, -0.6));
            float high = saturate(in.height / 34);
            float3 colour = mix(float3(0.010, 0.008, 0.040), float3(0.050, 0.010, 0.085), high);
            colour += float3(0.30, 0.025, 0.16) * pow(saturate(dot(in.normal, sun)), 2.0) * (0.25 + high);
            colour += float3(0.004, 0.018, 0.045) * saturate(dot(in.normal, moon));

            float2 wide = fwidth(in.cell);
            float2 side = min(in.cell, 1 - in.cell);
            // Lines across the valley are smeared by the speed, as on film.
            float smear = scene.course.x * 0.14;
            float2 thin = float2(
                smoothstep(wide.x * 1.5, 0.0, side.x),
                smoothstep(wide.y * 1.5 + smear, smear * 0.6, side.y)
                    * pow(wide.y * 1.5 / (wide.y * 1.5 + smear), 0.5));
            // Far away the lines are closer than the pixels, and become an even light.
            float2 seen = saturate(1.1 - wide * 2.8);
            float line = max(thin.x * seen.x, thin.y * seen.y);
            float2 near = exp(-side * float2(13, 24)) * seen;
            float glow = max(near.x, near.y) * 0.20;
            float3 neon = mix(float3(0.02, 0.62, 1.0), float3(1.0, 0.05, 0.62), smoothstep(0.03, 0.5, high));
            colour += neon * (line * 0.85 + glow) * (0.7 + 0.5 * scene.place.w);
            return float4(haze(colour, in.place.z), 1);
        }

        // MARK: Ship

        struct Vertex { float4 place; float4 normal; float4 colour; };
        struct Hull {
            float4 position [[position]];
            float3 place;
            float3 normal [[flat]];
            float3 colour [[flat]];
            float glow [[flat]];
        };
        vertex Hull shipCorner(
            uint id [[vertex_id]], constant Scene &scene [[buffer(0)]], const device Vertex *corners [[buffer(1)]]
        ) {
            Vertex corner = corners[id];
            float4 place = scene.ship * float4(corner.place.xyz, 1);
            Hull out;
            out.position = scene.camera * place;
            out.place = place.xyz;
            out.normal = normalize((scene.ship * float4(corner.normal.xyz, 0)).xyz);
            out.colour = corner.colour.rgb;
            out.glow = corner.place.w;
            return out;
        }
        fragment float4 shipColour(
            Hull in [[stage_in]], constant Scene &scene [[buffer(0)]], constant float4 &eye [[buffer(1)]]
        ) {
            float3 view = normalize(eye.xyz - in.place);
            float cool = saturate(dot(in.normal, normalize(float3(-0.55, 0.75, -0.6))));
            float warm = saturate(dot(in.normal, normalize(float3(0.8, -0.1, -0.35))));
            float sun = saturate(dot(in.normal, normalize(float3(0.0, 0.35, 1.0))));
            float3 colour = in.colour * (float3(0.05, 0.05, 0.09) + cool * float3(0.30, 0.52, 0.80)
                + warm * float3(0.62, 0.06, 0.34) + sun * float3(1.2, 0.35, 0.4));
            float edge = pow(1 - saturate(dot(in.normal, view)), 3.0);
            colour += edge * float3(0.55, 0.10, 0.38) * 0.5;
            float power = in.glow > 1 ? 0.25 + 0.75 * scene.place.z : 1.0;
            colour += in.colour * in.glow * power;
            return float4(colour, 1);
        }

        struct Flame { float4 position [[position]]; float2 at; };
        vertex Flame flameCorner(
            uint id [[vertex_id]], uint number [[instance_id]], constant Scene &scene [[buffer(0)]],
            constant float4 *nozzles [[buffer(1)]]
        ) {
            const float2 square[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
            float power = scene.place.z * (0.55 + 0.6 * scene.place.w);
            float4 middle = scene.camera * (scene.ship * float4(nozzles[number].xyz - float3(0, 0, 0.08), 1));
            Flame out;
            out.at = square[id];
            float2 size = float2(scene.camera[0][0], scene.camera[1][1]) * (0.30 + 0.55 * power);
            out.position = middle + float4(square[id] * size, 0, 0);
            return out;
        }
        fragment float4 flameColour(Flame in [[stage_in]], constant Scene &scene [[buffer(0)]]) {
            float far = length(in.at);
            float power = scene.place.z * (0.5 + 0.7 * scene.place.w);
            float fade = saturate(1 - far);
            float3 colour = float3(0.10, 0.45, 1.0) * fade * fade * 0.8 + float3(0.8, 0.95, 1.0) * pow(fade, 7.0) * 1.5;
            return float4(colour * power, 0);
        }
        """
}
