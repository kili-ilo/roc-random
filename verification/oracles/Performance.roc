import rand.Advanced
import rand.Random
import star.Bench
import star.Target

Performance :: [].{
	all : List(Target)
	all = [
		random_u64_workload,
		random_bounded_u64_workload,
		random_f64_workload,
		random_shuffle_workload,
		random_pcg_u64_workload,
		advanced_xoshiro_u64_workload,
		advanced_pcg_u32_workload,
		random_init_streams_workload,
		random_bool_scenario,
		advanced_xoshiro_bool_scenario,
		random_next_stream_scenario,
	]
}

# Complexity-checked scaling workloads (all must stay <= Linear) ---------------

random_u64_workload : Target
random_u64_workload = Bench.workload({
	name: "random-u64-list-xoshiro",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.step(Random.init({ seed: 42 }), Random.list(Random.u64, n)).value,
	max_growth: Linear,
})

random_bounded_u64_workload : Target
random_bounded_u64_workload = Bench.workload({
	name: "random-bounded-u64-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.step(Random.init({ seed: 42 }), Random.list(Random.bounded_u64(1, 1000), n)).value,
	max_growth: Linear,
})

random_f64_workload : Target
random_f64_workload = Bench.workload({
	name: "random-f64-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.step(Random.init({ seed: 42 }), Random.list(Random.f64(0.0, 1.0), n)).value,
	max_growth: Linear,
})

random_shuffle_workload : Target
random_shuffle_workload = Bench.workload({
	name: "random-shuffle-fisher-yates",
	cases: [128, 256, 512, 1024, 2048],
	setup: |n| (0.U64..<n).iter().collect(),
	run: |items| Random.step(Random.init({ seed: 42 }), Random.shuffle(items)).value,
	measure: Bench.input(|items| { count: items.len() }),
	max_growth: Linear,
})

random_pcg_u64_workload : Target
random_pcg_u64_workload = Bench.workload({
	name: "random-u64-list-pcg",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.step(Random.init({ seed: 42, algorithm: Pcg }), Random.list(Random.u64, n)).value,
	max_growth: Linear,
})

advanced_xoshiro_u64_workload : Target
advanced_xoshiro_u64_workload = Bench.workload({
	name: "advanced-xoshiro-u64-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Advanced.Xoshiro.step(Advanced.Xoshiro.seed(42), Advanced.Xoshiro.list(Advanced.Xoshiro.u64, n)).value,
	max_growth: Linear,
})

advanced_pcg_u32_workload : Target
advanced_pcg_u32_workload = Bench.workload({
	name: "advanced-pcg-u32-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Advanced.Pcg.step(Advanced.Pcg.seed(42), Advanced.Pcg.list(Advanced.Pcg.u32, n)).value,
	max_growth: Linear,
})

random_init_streams_workload : Target
random_init_streams_workload = Bench.workload({
	name: "random-init-independent-streams",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| {
		var $acc = 0.U64
		for stream in 0.U64..<n {
			{ value, .. } = Random.step(Random.init({ seed: 42, stream }), Random.u64)
			$acc = $acc.bitwise_xor(value)
		}
		$acc
	},
	max_growth: Linear,
})

# Fixed hot-path throughput scenarios ------------------------------------------

random_bool_scenario : Target
random_bool_scenario = Bench.scenario({
	name: "random-bool-10k",
	setup: || Random.init({ seed: 42 }),
	run: |initial| {
		var $state = initial
		var $trues = 0.U64
		for _ in 0.U64..<10_000 {
			{ value, state: $state } = Random.bool($state)
			if value {
				$trues = $trues + 1
			}
		}
		$trues
	},
})

advanced_xoshiro_bool_scenario : Target
advanced_xoshiro_bool_scenario = Bench.scenario({
	name: "advanced-xoshiro-bool-10k",
	setup: || Advanced.Xoshiro.seed(42),
	run: |initial| {
		var $state = initial
		var $trues = 0.U64
		for _ in 0.U64..<10_000 {
			{ value, state: $state } = Advanced.Xoshiro.bool($state)
			if value {
				$trues = $trues + 1
			}
		}
		$trues
	},
})

random_next_stream_scenario : Target
random_next_stream_scenario = Bench.scenario({
	name: "random-next-stream-100",
	setup: || Random.init({ seed: 42 }),
	run: |initial| {
		var $state = initial
		var $acc = 0.U64
		for _ in 0.U64..<100 {
			$state = $state.next_stream()
			$acc = $acc.bitwise_xor(Random.step($state, Random.u64).value)
		}
		$acc
	},
})
