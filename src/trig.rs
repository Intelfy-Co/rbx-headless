// Sines and the like, worked out in double precision and rounded once: the nearest f32,
// and the same one on every platform, where the platforms' own differ in the last digit.
macro_rules! rounded {
    ($($name:ident = $exact:ident($($arg:ident),+);)+) => {
        $(pub fn $name($($arg: f32),+) -> f32 {
            libm::$exact($(f64::from($arg)),+) as f32
        })+
    };
}
rounded! {
    sin = sin(angle);
    cos = cos(angle);
    asin = asin(sine);
    acos = acos(cosine);
    atan2 = atan2(y, x);
}
