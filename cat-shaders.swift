// Compiled at launch so building the app never needs the separate Metal toolchain.
let catShaders = #"""
#include <metal_stdlib>
using namespace metal;

// Every member is a float4 so the Swift mirror cannot drift out of alignment.
struct Pose {
    float4 canvas;    // origin, size of the drawing in cat units
    float4 rect;      // illustration frame
    float4 eyes[2];   // centre, radii
    float4 lids;      // tilt left, tilt right, upper lid left, upper lid right
    float4 skull;     // centre, radii
    float4 turn;      // yaw, pitch, roll, nose height
    float4 neck;      // shift x, shift y, chin, pivot y
    float4 ears[2];   // hinge, tip
    float4 earPose;   // swing left, fold left, swing right, fold right
    float4 chest;     // shift x, shift y, breath, centre x
    float4 gaze;      // x, y, pupil width, pupil height
    float4 air;       // time, fluff, wind, lower lid
    float4 seam;      // top, step, first contact row, tail puff
    float4 lift;      // sway, lag, kick left, kick right
    float4 mood;      // tail swing in the lifted pose, saturation of the iris glow, unused, opacity
    float4 spine[18]; // nine joints: rest xy, posed xy, then nine angles
};

constant int GRID = 21;
constexpr sampler paint(filter::linear, mip_filter::linear, address::clamp_to_zero);

struct Fur {
    float4 position [[position]];
    float2 at;        // resting position in cat units
    float2 pushed;    // soft-body displacement
    float shade;
};

float2 spin(float2 p, float a) { float s = sin(a), c = cos(a); return float2(p.x*c - p.y*s, p.x*s + p.y*c); }

float4 place(float2 p, constant Pose &pose) {
    float2 n = (p - pose.canvas.xy)/pose.canvas.zw;
    return float4(n.x*2 - 1, 1 - n.y*2, 0, 1);
}

// Cubic B-spline over the simulated grid. Bilinear would show the cells.
float2 soften(float2 uv, constant float4 *grid) {
    float2 g = clamp(uv, 0.0, 1.0)*float(GRID - 1), f = fract(g);
    int2 cell = int2(floor(g));
    float4 wx = float4(pow(1 - f.x, 3), 3*f.x*f.x*f.x - 6*f.x*f.x + 4, 0, f.x*f.x*f.x)/6;
    float4 wy = float4(pow(1 - f.y, 3), 3*f.y*f.y*f.y - 6*f.y*f.y + 4, 0, f.y*f.y*f.y)/6;
    wx.z = 1 - wx.x - wx.y - wx.w;
    wy.z = 1 - wy.x - wy.y - wy.w;
    float2 sum = 0;
    for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
        int2 c = clamp(cell + int2(i - 1, j - 1), 0, GRID - 1);
        sum += grid[c.y*GRID + c.x].xy*wx[i]*wy[j];
    }
    return sum;
}

float2 meshPoint(uint id, uint cells) {
    uint quad = id/6, corner = id%6;
    uint2 cell = uint2(quad%cells, quad/cells);
    const uint2 corners[6] = {{0,0},{1,0},{0,1},{1,0},{1,1},{0,1}};
    return float2(cell + corners[corner])/float(cells);
}

float2 swingEar(float2 p, constant float4 &ear, float swing, float fold, float side, float middle) {
    float2 axis = ear.zw - ear.xy, d = p - ear.xy;
    float reach = length(axis);
    axis /= reach;
    float along = dot(d, axis)/reach;
    float w = smoothstep(-0.15, 0.6, along)*smoothstep(3.0, 13.0, side*(p.x - middle));
    d -= axis*dot(d, axis)*fold*0.34*w;
    return ear.xy + spin(d, side*swing*w);
}

vertex Fur bodyVertex(uint id [[vertex_id]], constant Pose &pose [[buffer(0)]], constant float4 *grid [[buffer(1)]]) {
    Fur out;
    float2 uv = meshPoint(id, 72);
    float2 p = pose.rect.xy + uv*pose.rect.zw;
    out.at = p;
    out.pushed = soften(uv, grid);
    float2 rest = p;
    float middle = pose.skull.x;
    p = swingEar(p, pose.ears[0], pose.earPose.x, pose.earPose.y, -1, middle);
    p = swingEar(p, pose.ears[1], pose.earPose.z, pose.earPose.w, 1, middle);

    // Turn the painted head as a shallow dome with a raised muzzle.
    float2 h = p - pose.skull.xy;
    float rim = saturate(1 - dot(h/pose.skull.zw, h/pose.skull.zw));
    float2 muzzle = float2(h.x, p.y - pose.turn.w - 3)/float2(11, 9);
    float z = pose.skull.z*0.72*rim*sqrt(rim) + 6.5*exp(-dot(muzzle, muzzle)) - 7*(1 - rim);
    float2 turned;
    turned.x = h.x*cos(pose.turn.x) + z*sin(pose.turn.x);
    turned.y = h.y*cos(pose.turn.y) + z*sin(pose.turn.y);
    float2 hinge = float2(middle, pose.neck.w);
    turned = hinge + spin(pose.skull.xy + turned - hinge, pose.turn.z) + pose.neck.xy;

    float v = uv.y;
    float torso = 1 - smoothstep(0.52, 0.94, v);
    float belly = smoothstep(0.3, 0.62, v)*(1 - smoothstep(0.82, 1.0, v));
    float2 bodied = p + pose.chest.xy*torso;
    bodied.x += (p.x - pose.chest.w)*pose.chest.z*0.024*belly;
    bodied.y -= pose.chest.z*1.15*torso;
    float headed = 1 - smoothstep(pose.neck.z - 5, pose.neck.z + 34, rest.y);
    turned.y -= pose.chest.z*0.8;
    p = mix(bodied, turned, headed) + out.pushed;

    // Move the light across the dome as it turns. Fur catches light when stroked against its lie.
    float2 n = clamp(h/pose.skull.zw, -1.2, 1.2);
    float facing = sqrt(saturate(1 - dot(n, n)));
    float light = -facing*(0.40*pose.turn.x + 0.50*pose.turn.y) - 0.73*(n.x*pose.turn.x + n.y*pose.turn.y);
    out.shade = 0.62*headed*light - 0.022*dot(out.pushed, float2(0.45, 0.9));
    out.position = place(p, pose);
    return out;
}

vertex Fur tailVertex(uint id [[vertex_id]], constant Pose &pose [[buffer(0)]], constant float4 *grid [[buffer(1)]]) {
    Fur out;
    float2 uv = meshPoint(id, 48)*float2(0.55, 0.72) + float2(0.45, 0.28);
    float2 p = pose.rect.xy + uv*pose.rect.zw;
    out.at = p;
    out.pushed = soften(uv, grid);
    float first = pose.spine[0].y, last = pose.spine[8].y;
    float s = clamp((p.y - first)/(last - first), 0.0, 1.0)*8;
    int i = min(int(s), 7);
    float f = smoothstep(0.0, 1.0, s - i);
    float puff = 1 + pose.seam.w*smoothstep(0.5, 3.0, s);
    float2 posed = 0;
    for (int k = 0; k < 2; k++) {
        float4 joint = pose.spine[i + k];
        float2 d = (p - joint.xy)*float2(puff, 1);
        posed += (joint.zw + spin(d, pose.spine[9 + i + k].x))*(k == 0 ? 1 - f : f);
    }
    out.shade = -0.16*pose.spine[9 + i].x;
    out.position = place(posed + out.pushed, pose);
    return out;
}

float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7)))*43758.5453); }
float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f*f*(3 - 2*f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}

float seamAt(float y, constant Pose &pose, constant float *seam) {
    float r = clamp((y - pose.seam.x)/pose.seam.y, 0.0, 86.0);
    int i = int(r);
    return mix(seam[i], seam[i + 1], fract(r));
}

float2 breeze(float2 p, constant Pose &pose) {
    float t = pose.air.x;
    float2 n = float2(noise(p*0.11 + float2(t*0.55, t*0.2)), noise(p*0.11 + float2(7 - t*0.4, t*0.35))) - 0.5;
    n += 0.45*(float2(noise(p*0.34 - t*0.9), noise(p*0.34 + 9 + t*0.8)) - 0.5);
    return n*pose.air.y*(1.15 + 3.4*pose.air.z);
}

// Mirrored and lid-dragged lookups jump, so take the detail level from the mesh instead.
struct Grain { float2 dx, dy; };
Grain grain(float2 at, constant Pose &pose) { return { dfdx(at)/pose.rect.zw*0.66, dfdy(at)/pose.rect.zw*0.66 }; }
float4 coat(texture2d<float> art, float2 p, Grain g, constant Pose &pose) {
    float4 c = art.sample(paint, (p - pose.rect.xy)/pose.rect.zw, gradient2d(g.dx, g.dy));
    return c*smoothstep(0.02, 0.10, c.a); // drop stray specks around the cutout
}

// Paint one eye. Closing lids are grown from the fur just outside the painted rim.
float4 drawEye(texture2d<float> art, float2 p, Grain g, int side, float4 under, constant Pose &pose) {
    float4 eye = pose.eyes[side];
    float tilt = pose.lids[side], upper = pose.lids[2 + side], lower = pose.air.w;
    float2 e = spin(p - eye.xy, -tilt)/eye.zw;
    const float rim = 1.62;
    if (dot(e, e) > rim*rim) return under;
    float x = clamp(e.x, -1.0, 1.0);
    float arc = sqrt(1 - x*x), hollow = sqrt(max(0.0, rim*rim - e.x*e.x));
    // The painted eyes slant. Closed lids level out into a relaxed curve, or the cat looks cross.
    float level = -tan(tilt)*eye.z/eye.w*e.x;
    float meet = clamp(0.46 - 0.42*e.x*e.x + 1.25*level, -0.75, 0.80);
    float top = mix(-hollow, meet, upper), bottom = mix(hollow, meet, saturate(lower*0.62*(1 - upper) + smoothstep(0.55, 1.0, upper)));
    float4 result = under;
    float hem = 0.10;
    float lidded = max(smoothstep(hem, -hem, e.y - top)*smoothstep(0.0, 0.06, upper), smoothstep(-hem, hem, e.y - bottom)*smoothstep(0.0, 0.06, max(lower, upper)));
    if (lidded > 0) {
        float4 brow = coat(art, eye.xy + spin(float2(e.x, -2*hollow - e.y)*eye.zw, tilt), g, pose);
        float4 cheek = coat(art, eye.xy + spin(float2(e.x, 2*hollow - e.y)*eye.zw, tilt), g, pose);
        float4 skin = mix(brow, cheek, smoothstep(-0.35, 0.65, e.y - mix(top, meet, 0.5)));
        // A lid bulges over the eyeball: light on top, darker toward the lashes.
        float bulge = dot(e, e)/(rim*rim);
        skin.rgb *= 1 + (0.07 - 0.20*smoothstep(-0.8, 0.0, e.y - top)*step(e.y, top))*saturate(1 - 1.4*bulge);
        result = mix(under, skin, lidded);
    }
    top = max(top, -arc);
    float2 fine = float2(length(dfdx(p)), length(dfdy(p)))/eye.w;
    float soft = max(fine.x, fine.y)*1.2 + 0.02;
    float inside = smoothstep(-soft, soft, e.y - top)*smoothstep(-soft, soft, bottom - e.y)*smoothstep(1.0, 0.97, length(e))
        *smoothstep(0.02, 0.20, bottom - top);
    if (inside > 0) {
        float3 iris = under.rgb/max(under.a, 0.01);
        float2 look = pose.gaze.xy*float2(0.36, 0.30);
        float2 r = (e - look)*float2(1, eye.w/eye.z);
        float radius = length(r), around = atan2(r.y, r.x);
        // Fibres, a darker outer ring, and light pooling opposite the highlight.
        float fibre = noise(float2(around*9, radius*2.5)) + 0.6*noise(float2(around*23, radius*4));
        iris *= 0.90 + 0.24*(fibre - 0.8)*smoothstep(0.12, 0.5, radius);
        iris *= 1 + 0.36*smoothstep(-0.2, 0.9, e.y + e.x*0.4)*(1 - smoothstep(0.75, 1.0, length(e)));
        iris *= mix(1.0, 0.50, smoothstep(0.66, 1.02, length(e)));
        iris = mix(iris, iris*float3(1.18, 1.10, 0.78), smoothstep(0.55, 0.2, radius)*0.5);
        // Two crossing arcs make a slit that rounds out as the pupil opens.
        float2 pupil = r/float2(pose.gaze.z, pose.gaze.w);
        float slit = abs(pupil.x) + pow(abs(pupil.y), 2.0);
        float roundness = smoothstep(0.24, 0.52, pose.gaze.z);
        float shape = mix(slit, length(pupil), roundness);
        float blur = soft*mix(3.2, 1.8, roundness);
        iris = mix(float3(0.035, 0.04, 0.055), iris, smoothstep(1 - blur, 1 + blur, shape));
        iris *= mix(0.52, 1.0, smoothstep(0.0, 0.62, e.y - top));
        float2 glint = (e - float2(-0.30, -0.36) + pose.turn.xy*float2(0.5, 0.4))*float2(1, eye.w/eye.z);
        float2 small = (e - float2(0.40, 0.46) - pose.turn.xy*float2(0.3, 0.3))*float2(1, eye.w/eye.z);
        iris = mix(iris, float3(1), 0.95*smoothstep(0.23, 0.13, length(glint)) + 0.22*smoothstep(0.13, 0.05, length(small)));
        result = mix(result, float4(iris*under.a, under.a), inside);
    }
    // Lashes follow the moving lid and taper into both corners.
    float taper = smoothstep(1.16, 0.55, abs(e.x));
    float thick = mix(0.05, 0.12, taper);
    float line = exp(-pow((e.y - top)/thick, 2.0))*smoothstep(0.04, 0.35, upper)*smoothstep(1.16, 0.98, abs(e.x));
    line = max(line, 0.55*exp(-pow((e.y - bottom)/0.08, 2.0))*smoothstep(0.15, 0.5, lower)*smoothstep(1.0, 0.8, abs(e.x)));
    result.rgb = mix(result.rgb, float3(0.09, 0.065, 0.06)*result.a, 0.86*line);
    return result;
}

float4 lit(float4 c, float shade) {
    c.rgb = shade > 0 ? c.rgb + (c.a - c.rgb)*c.rgb*min(shade, 0.5)*1.6 : c.rgb*(1 + max(shade, -0.5));
    return c;
}

fragment float4 bodyFragment(Fur in [[stage_in]], constant Pose &pose [[buffer(0)]], constant float *seam [[buffer(1)]], texture2d<float> art [[texture(0)]]) {
    float2 p = in.at;
    Grain g = grain(p, pose);
    float2 face = (p - pose.skull.xy)/(pose.skull.zw*0.95);
    float loose = smoothstep(0.55, 1.25, length(face));
    float2 q = p + breeze(p, pose)*loose;
    float4 c = coat(art, q, g, pose);
    if (p.y > pose.seam.x) c *= 1 - smoothstep(-0.35, 0.35, q.x - seamAt(q.y, pose, seam));
    c = drawEye(art, p, g, 0, c, pose);
    c = drawEye(art, p, g, 1, c, pose);
    return lit(c, in.shade);
}

fragment float4 tailFragment(Fur in [[stage_in]], constant Pose &pose [[buffer(0)]], constant float *seam [[buffer(1)]], texture2d<float> art [[texture(0)]]) {
    float2 p = in.at + breeze(in.at, pose)*1.2;
    Grain g = grain(in.at, pose);
    if (p.y < pose.seam.x) return 0;
    float past = p.x - seamAt(p.y, pose, seam);
    // Hairs from the body cross the seam, so clean tail fur starts a little past it.
    const float clean = 2.6;
    float covered = p.y - pose.seam.z;
    if (past >= clean || (covered < 0 && past >= 0)) return lit(coat(art, p, g, pose), in.shade);
    if (covered < 0) return 0;
    // The body hid this side of the tail. Mirror visible fur into the gap, tapering toward the top.
    float reach = clamp(covered*0.42, 0.0, 13.0);
    float fade = smoothstep(-reach - 1.0, -reach + 1.5, past);
    float4 c = coat(art, float2(p.x + 2*(clean - past), p.y), g, pose)*fade;
    c.rgb *= mix(1.0, 0.80, smoothstep(clean, -4.0, past));
    return lit(c, in.shade);
}

// The pickup illustration hangs from the hand like a loose double pendulum.
vertex Fur liftVertex(uint id [[vertex_id]], constant Pose &pose [[buffer(0)]], constant float4 *grid [[buffer(1)]]) {
    Fur out;
    float2 uv = meshPoint(id, 72);
    float2 p = pose.rect.xy + uv*pose.rect.zw;
    out.at = p;
    out.pushed = soften(uv, grid);
    float2 hand = float2(126, 34);
    float foot = smoothstep(0.79, 0.95, uv.y);
    float right = smoothstep(0.38, 0.45, uv.x);
    p += foot*float2(mix(pose.lift.z, -pose.lift.w, right)*3.2, -abs(mix(pose.lift.z, pose.lift.w, right))*4.5);
    float2 root = pose.rect.xy + float2(0.62, 0.84)*pose.rect.zw;
    float tail = smoothstep(0.62, 0.80, uv.x)*smoothstep(0.46, 0.56, uv.y);
    p = root + spin(p - root, pose.mood.x*tail);
    float drop = saturate((p.y - hand.y)/175);
    p = hand + spin(p - hand, pose.lift.x + pose.lift.y*drop*drop);
    out.shade = -0.014*dot(out.pushed, float2(0.5, 1));
    out.position = place(p + out.pushed + pose.chest.xy, pose);
    return out;
}

fragment float4 liftFragment(Fur in [[stage_in]], constant Pose &pose [[buffer(0)]], texture2d<float> art [[texture(0)]]) {
    return lit(coat(art, in.at, grain(in.at, pose), pose), in.shade);
}

struct Sprite {
    float4 frame;   // centre, half size
    float4 look;    // rotation, opacity, kind, value
    float4 tint;
};
struct SpriteOut {
    float4 position [[position]];
    float2 uv;
    float4 look [[flat]];
    float4 tint [[flat]];
};
vertex SpriteOut spriteVertex(uint id [[vertex_id]], uint n [[instance_id]], constant Pose &pose [[buffer(0)]], constant Sprite *sprites [[buffer(1)]]) {
    const float2 corners[4] = {{-1,-1},{1,-1},{-1,1},{1,1}};
    Sprite s = sprites[n];
    SpriteOut out;
    out.uv = corners[id]*0.5 + 0.5;
    out.position = place(s.frame.xy + spin(corners[id]*s.frame.zw, s.look.x), pose);
    out.look = s.look;
    out.tint = s.tint;
    return out;
}
fragment float4 spriteFragment(SpriteOut in [[stage_in]], texture2d<float> art [[texture(0)]]) {
    int kind = int(in.look.z);
    float2 d = in.uv*2 - 1;
    if (kind == 1) {        // soft shadow
        float a = in.look.y*pow(saturate(1 - dot(d, d)), 1.6);
        return float4(0, 0, 0, a);
    } else if (kind == 2) { // key glow: a ring expanding from the struck key
        float r = length(d), age = in.look.w;
        float ring = exp(-pow((r - age)/0.16, 2.0))*(1 - age) + 0.8*exp(-r*r*14)*pow(1 - age, 2.0);
        float a = saturate(ring*in.look.y)*smoothstep(1.0, 0.8, r);
        return float4(in.tint.rgb, 1)*a*0.62;
    }
    return art.sample(paint, in.uv, bias(-0.4))*in.tint*in.look.y;
}

struct Limb { float4 point; }; // position, texture coordinate
struct LimbOut { float4 position [[position]]; float2 uv; };
vertex LimbOut limbVertex(uint id [[vertex_id]], constant Pose &pose [[buffer(0)]], constant Limb *limb [[buffer(1)]]) {
    LimbOut out;
    out.position = place(limb[id].point.xy, pose);
    out.uv = limb[id].point.zw;
    return out;
}
fragment float4 limbFragment(LimbOut in [[stage_in]], constant float4 &look [[buffer(0)]], texture2d<float> art [[texture(0)]]) {
    if (look.x > 0) return float4(0, 0, 0, art.sample(paint, in.uv, bias(2.0)).a*look.x);
    float4 c = art.sample(paint, in.uv, bias(-0.6));
    // Melt the painted shoulder into the chest.
    return c*smoothstep(0.0, look.y, in.uv.y);
}

fragment float4 groupFragment(SpriteOut in [[stage_in]], texture2d<float> art [[texture(0)]]) {
    return art.sample(paint, in.uv, level(0))*in.look.y;
}
"""#
