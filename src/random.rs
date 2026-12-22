// Separate PCG-XSH-RR streams. The increment and the integer/double draw
// widths follow Luau's VM/src/lmathlib.cpp, and give the numbers Studio's Random
// gives for the same seed.
// A stream is called to draw and copied with stream:copy(), for Random:Clone.
use mlua::{Lua, MetaMethod, Result, Table, UserData, UserDataMethods};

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
        // The two 32-bit halves of one draw, low first.
        methods.add_method_mut("halves", |_, this, ()| {
            Ok((this.draw() as f64, this.draw() as f64))
        });
        methods.add_method("copy", |_, this, ()| Ok(this.clone()));
    }
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    host.set(
        "stream",
        lua.create_function(|_, seed: f64| {
            if !seed.is_finite() {
                return Err(mlua::Error::runtime("invalid seed"));
            }
            let mut stream = Stream(105u64.wrapping_add(seed.floor() as i64 as u64));
            stream.draw();
            Ok(stream)
        })?,
    )
}
