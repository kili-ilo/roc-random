use rand_xoshiro::rand_core::{RngCore, SeedableRng};
use rand_xoshiro::Xoshiro256PlusPlus;

fn line<T: std::fmt::Display>(name: &str, mut rng: Xoshiro256PlusPlus, count: usize, f: fn(&mut Xoshiro256PlusPlus) -> T) {
    let values: Vec<String> = (0..count).map(|_| f(&mut rng).to_string()).collect();
    println!("{name}: {}", values.join(" "));
}

fn main() {
    let mut bytes = [0u8; 32];
    for (i, word) in [1u64, 2, 3, 4].iter().enumerate() {
        bytes[i * 8..i * 8 + 8].copy_from_slice(&word.to_le_bytes());
    }
    let seed = Xoshiro256PlusPlus::seed_from_u64;
    let mut jumped = seed(7);
    jumped.jump();
    let mut long_jumped = seed(7);
    long_jumped.long_jump();

    line("u64 state=1,2,3,4", Xoshiro256PlusPlus::from_seed(bytes), 10, |r| r.next_u64());
    line("u64 seed=0", seed(0), 4, |r| r.next_u64());
    line("u64 seed=42", seed(42), 4, |r| r.next_u64());
    line("u64 seed=18446744073709551615", seed(u64::MAX), 4, |r| r.next_u64());
    line("u32 seed=42", seed(42), 4, |r| r.next_u32());
    line("u64 seed=7 jump", jumped, 3, |r| r.next_u64());
    line("u64 seed=7 long_jump", long_jumped, 3, |r| r.next_u64());
}
