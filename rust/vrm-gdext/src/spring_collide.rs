//! 揺れもの (SpringBone) の当たり判定を、関節 1 つにつき 1 回の呼び出しでまとめて行う。
//! GDScript の vrm_springbone.gd の当たり判定 (最大 3 周、押し出したら骨の長さへ戻す) と同じ計算。
//!
//! コライダーは 1 つにつき STRIDE 個の数で並べる:
//!   [形, p0.x, p0.y, p0.z, p1.x, p1.y, p1.z, 半径, 囲む球の中心 x, y, z, 囲む球の半径]
//!   形: 0 = 球, 1 = カプセル, 2 = 球の内側, 3 = カプセルの内側, 4 = 平面 (p1 は法線)
//!   囲む球の半径が負なら、先に飛ばす判定をしない。

use godot::prelude::*;

pub const STRIDE: usize = 12;

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct VrmSpringCollide {
    base: Base<RefCounted>,
}

#[godot_api]
impl VrmSpringCollide {
    /// 先端 tail を、slots に挙げたコライダーで押し出した位置を返す (最大 3 周。動かなくなったら終わる)。
    #[func]
    fn resolve(
        &self,
        tail: Vector3,
        head: Vector3,
        hit_radius: f32,
        bone_length: f32,
        data: PackedFloat32Array,
        slots: PackedInt32Array,
    ) -> Vector3 {
        resolve_tail(tail, head, hit_radius, bone_length, data.as_slice(), slots.as_slice())
    }
}

pub fn resolve_tail(
    tail: Vector3,
    head: Vector3,
    hit_radius: f32,
    bone_length: f32,
    data: &[f32],
    slots: &[i32],
) -> Vector3 {
    let mut tail_world = tail;
    for _pass in 0..3 {
        let mut pass_hit = false;
        for &slot in slots {
            if slot < 0 {
                continue;
            }
            let o = slot as usize * STRIDE;
            if o + STRIDE > data.len() {
                continue;
            }
            let c = &data[o..o + STRIDE];
            let bs_r = c[11];
            if bs_r >= 0.0 {
                let rr = bs_r + hit_radius;
                let bc = Vector3::new(c[8], c[9], c[10]);
                if (tail_world - bc).length_squared() >= rr * rr {
                    continue;
                }
            }
            let next = apply_collider(c, tail_world, head, hit_radius, bone_length);
            if (next - tail_world).length_squared() > 1e-10 {
                tail_world = next;
                pass_hit = true;
            }
        }
        if !pass_hit {
            break;
        }
    }
    tail_world
}

fn apply_collider(c: &[f32], tail: Vector3, head: Vector3, hit_radius: f32, bone_length: f32) -> Vector3 {
    let pushed = resolve_collider(c, tail, hit_radius);
    if pushed != tail {
        let d = pushed - head;
        if d.length_squared() > 1e-10 {
            return head + d.normalized() * bone_length;
        }
    }
    tail
}

fn closest_point_segment(p: Vector3, a: Vector3, b: Vector3) -> Vector3 {
    let ab = b - a;
    let denom = ab.length_squared();
    if denom < 1e-10 {
        return a;
    }
    let t = ((p - a).dot(ab) / denom).clamp(0.0, 1.0);
    a + ab * t
}

fn push_out(center: Vector3, tail: Vector3, r: f32) -> Vector3 {
    let d = tail - center;
    let dist = d.length();
    if dist < r && dist > 1e-6 {
        return center + (d / dist) * r;
    } else if dist <= 1e-6 && r > 0.0 {
        return center + Vector3::UP * r;
    }
    tail
}

fn push_in(center: Vector3, tail: Vector3, r: f32) -> Vector3 {
    let d = tail - center;
    let dist = d.length();
    if dist > r && dist > 1e-6 {
        return center + (d / dist) * r;
    }
    tail
}

fn resolve_collider(c: &[f32], tail: Vector3, hit_radius: f32) -> Vector3 {
    let shape = c[0] as i32;
    let p0 = Vector3::new(c[1], c[2], c[3]);
    let p1 = Vector3::new(c[4], c[5], c[6]);
    let col_r = c[7];
    match shape {
        0 => push_out(p0, tail, col_r + hit_radius),
        1 => push_out(closest_point_segment(tail, p0, p1), tail, col_r + hit_radius),
        2 => push_in(p0, tail, (col_r - hit_radius).max(0.0)),
        3 => push_in(closest_point_segment(tail, p0, p1), tail, (col_r - hit_radius).max(0.0)),
        4 => {
            let signed_dist = (tail - p0).dot(p1);
            if signed_dist < hit_radius {
                tail + p1 * (hit_radius - signed_dist)
            } else {
                tail
            }
        }
        _ => tail,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sphere(c: Vector3, r: f32) -> Vec<f32> {
        vec![0.0, c.x, c.y, c.z, 0.0, 0.0, 0.0, r, c.x, c.y, c.z, r]
    }

    #[test]
    fn pushes_tail_out_of_sphere_and_keeps_bone_length() {
        let data = sphere(Vector3::new(0.0, 0.0, 0.0), 0.1);
        let head = Vector3::new(0.0, 0.3, 0.0);
        let tail = Vector3::new(0.06, 0.06, 0.0);
        let out = resolve_tail(tail, head, 0.0, 0.25, &data, &[0]);
        assert!(((out - head).length() - 0.25).abs() < 1e-5, "骨の長さが変わった: {out:?}");
        assert!(out.length() > tail.length() + 1e-3, "外へ押し出されていない: {out:?}");
    }

    #[test]
    fn far_tail_is_untouched() {
        let data = sphere(Vector3::new(5.0, 0.0, 0.0), 0.1);
        let tail = Vector3::new(0.0, 0.0, 0.0);
        let out = resolve_tail(tail, Vector3::new(0.0, 0.2, 0.0), 0.02, 0.2, &data, &[0]);
        assert_eq!(out, tail);
    }

    #[test]
    fn plane_pushes_along_normal() {
        let data = vec![4.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0];
        let head = Vector3::new(0.0, 0.2, 0.0);
        let tail = Vector3::new(0.15, 0.0, 0.0) + Vector3::new(0.0, -0.05, 0.0);
        let out = resolve_tail(tail, head, 0.0, 0.25, &data, &[0]);
        assert!(out.y > tail.y + 1e-3, "上へ押し出されていない: {out:?}");
        assert!(((out - head).length() - 0.25).abs() < 1e-5, "骨の長さが変わった: {out:?}");
    }
}
