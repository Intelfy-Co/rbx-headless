// Separate PCG-XSH-RR streams. The increment and the integer/double draw
// widths follow Luau's VM/src/lmathlib.cpp, and give the numbers Studio's Random
// gives for the same seed.
// A stream is called to draw and copied with stream:copy(), for Random:Clone.
use mlua::{AnyUserData, Lua, MetaMethod, Result, Table, UserData, UserDataMethods};

#[derive(Clone)]
struct Stream(u64);

impl Stream {
    fn draw(&mut self) -> u32 {
        let x = self.0;
        self.0 = x.wrapping_mul(6364136223846793005).wrapping_add(105);
        ((((x >> 18) ^ x) >> 27) as u32).rotate_right((x >> 59) as u32)
    }
}

impl UserData for Stream {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_meta_method_mut(MetaMethod::Call, |_, this, width: Option<u32>| {
            if let Some(width) = width {
                return Ok(((this.draw() as u64 * width as u64) >> 32) as f64);
            }
            let x = this.draw() as u64 | ((this.draw() as u64) << 32);
            Ok(x as f64 / 18446744073709551616.0)
        });
        // A whole number from one bound to the other, in either order. Bounds lose their
        // fraction, and each range takes the draw Studio's takes: 32 bits, or 64 when
        // the range needs them.
        methods.add_method_mut("integer", |_, this, (a, b): (f64, f64)| {
            let (a, b) = (a as i64, b as i64);
            let (low, high) = (a.min(b), a.max(b));
            let range = high.wrapping_sub(low) as u64;
            let offset = if range < u32::MAX as u64 {
                (this.draw() as u64 * (range + 1)) >> 32
            } else {
                let wide = this.draw() as u64 | ((this.draw() as u64) << 32);
                if range == u32::MAX as u64 {
                    wide >> 32
                } else {
                    ((wide as u128 * range as u128) >> 64) as u64
                }
            };
            Ok(low.wrapping_add(offset as i64) as f64)
        });
        // A direction: the height from the whole draw and the turn from its lower half,
        // in 32-bit numbers.
        methods.add_method_mut("direction", |_, this, ()| {
            let (low, high) = (this.draw() as u64, this.draw() as u64);
            let whole = (low | (high << 32)) as f64 / 18446744073709551616.0;
            let z = 2.0 * whole as f32 - 1.0;
            let turn = std::f32::consts::TAU * (low as f64 / 4294967296.0) as f32;
            let radius = (1.0 - z * z).max(0.0).sqrt();
            Ok((
                (radius * crate::trig::cos(turn)) as f64,
                (radius * crate::trig::sin(turn)) as f64,
                z as f64,
            ))
        });
        methods.add_method("same", |_, this, other: AnyUserData| {
            Ok(this.0 == other.borrow::<Stream>()?.0)
        });
        methods.add_method("copy", |_, this, ()| Ok(this.clone()));
    }
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    host.set(
        "stream",
        lua.create_function(|_, seed: f64| {
            // A seed that no 64-bit whole number holds counts as 0.
            let seed = seed.floor();
            let seed = if seed.abs() < 9223372036854775808.0 {
                seed as i64
            } else {
                0
            };
            let mut stream = Stream(105u64.wrapping_add(seed as u64));
            stream.draw();
            Ok(stream)
        })?,
    )
}
