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
		random_philox_u64_workload,
		advanced_xoshiro_u64_workload,
		advanced_pcg_u32_workload,
		advanced_philox_u64_workload,
		random_init_streams_workload,
		random_init_pcg_streams_workload,
		random_normal_workload,
		advanced_distributions_xoshiro_normal_workload,
		random_exponential_workload,
		random_triangular_workload,
		random_gamma_workload,
		beta_workload("random-beta-list", 5.0),
		beta_workload("random-beta-skew-list", 0.05),
		random_poisson_workload,
		random_binomial_workload,
		truncated_pert_workload,
		poisson_table_workload,
		nb2_table_scenario,
		advanced_distributions_quantiles_workload,
		choice_weighted_by_categories_workload,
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
	run: |n| Random.step(Random.init({ seed: 42 }), Random.list(unwrap_bench_gen(Random.f64(0.0, 1.0)), n)).value,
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

random_philox_u64_workload : Target
random_philox_u64_workload = Bench.workload({
	name: "random-u64-list-philox",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.step(Random.init({ seed: 42, algorithm: Philox }), Random.list(Random.u64, n)).value,
	max_growth: Linear,
})

advanced_xoshiro_u64_workload : Target
advanced_xoshiro_u64_workload = Bench.workload({
	name: "advanced-xoshiro-u64-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.Advanced.Xoshiro.step(Random.Advanced.Xoshiro.seed(42), Random.Advanced.Xoshiro.list(Random.Advanced.Xoshiro.u64, n)).value,
	max_growth: Linear,
})

advanced_pcg_u32_workload : Target
advanced_pcg_u32_workload = Bench.workload({
	name: "advanced-pcg-u32-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.Advanced.Pcg.step(Random.Advanced.Pcg.seed(42), Random.Advanced.Pcg.list(Random.Advanced.Pcg.u32, n)).value,
	max_growth: Linear,
})

advanced_philox_u64_workload : Target
advanced_philox_u64_workload = Bench.workload({
	name: "advanced-philox-u64-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| Random.Advanced.Philox.step(Random.Advanced.Philox.seed(42), Random.Advanced.Philox.list(Random.Advanced.Philox.u64, n)).value,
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

# Keep the algorithm static in both workloads to measure specialized calls.
random_init_pcg_streams_workload : Target
random_init_pcg_streams_workload = Bench.workload({
	name: "random-init-pcg-streams",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| n,
	run: |n| {
		var $acc = 0.U64
		for stream in 0.U64..<n {
			{ value, .. } = Random.step(Random.init({ seed: 42, stream, algorithm: Pcg }), Random.u64)
			$acc = $acc.bitwise_xor(value)
		}
		$acc
	},
	max_growth: Linear,
})

# Non-uniform distribution and weighted-choice scaling workloads ---------------

unwrap_bench_gen : Try(a, _) -> a
unwrap_bench_gen = |res|
	match res {
		Ok(gen) => gen
		Err(_) => crash "Performance: invalid benchmark distribution config"
	}

random_normal_workload : Target
random_normal_workload = Bench.workload({
	name: "random-normal-list",
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.normal({ mean: 10.0, std_dev: 2.0 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

advanced_distributions_xoshiro_normal_workload : Target
advanced_distributions_xoshiro_normal_workload = Bench.workload({
	name: "advanced-distributions-xoshiro-normal-list",
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.Advanced.Distributions.normal(Random.Advanced.Xoshiro.unit_open_f64, { mean: 10.0, std_dev: 2.0 })) },
	run: |{ n, gen }| Random.Advanced.Xoshiro.step(Random.Advanced.Xoshiro.seed(42), Random.Advanced.Xoshiro.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

random_exponential_workload : Target
random_exponential_workload = Bench.workload({
	name: "random-exponential-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| { n, gen: unwrap_bench_gen(Random.exponential({ rate: 1.5 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

random_triangular_workload : Target
random_triangular_workload = Bench.workload({
	name: "random-triangular-list",
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.triangular({ lo: 0.0, hi: 10.0, mode: 3.0 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

random_gamma_workload : Target
random_gamma_workload = Bench.workload({
	name: "random-gamma-list",
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.gamma({ shape: 2.5, scale: 1.5 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

beta_workload : Str, F64 -> Target
beta_workload = |name, beta| Bench.workload({
	name,
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.beta({ alpha: 2.0, beta })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

random_poisson_workload : Target
random_poisson_workload = Bench.workload({
	name: "random-poisson-list",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| { n, gen: unwrap_bench_gen(Random.poisson({ lambda: 12.0 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

random_binomial_workload : Target
random_binomial_workload = Bench.workload({
	name: "random-binomial-list",
	cases: [200, 400, 800, 1600],
	setup: |n| { n, gen: unwrap_bench_gen(Random.binomial({ trials: 30, probability: 0.4 })) },
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

# This path evaluates an inverse beta CDF per draw. Benchmarking only
# untruncated beta sampling would miss changes to Newton convergence.
truncated_pert_workload : Target
truncated_pert_workload = Bench.workload({
	name: "truncated-pert-list",
	cases: [20, 40, 80, 160],
	setup: |n| {
		gen = Random.Advanced.Distributions.pert(Random.unit_open_f64, { lo: 0.0, mode: 0.3, hi: 1.0, bounds: Above(0.5) })
		{ n, gen: unwrap_bench_gen(gen) }
	},
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

# Time compilation separately from draws. The support grows with sqrt(lambda).
poisson_table_workload : Target
poisson_table_workload = Bench.workload({
	name: "poisson-table-build",
	cases: [8, 16, 32, 64, 128],
	setup: |n| n,
	run: |n| match Random.Advanced.Distributions.poisson_table({ lambda: (n * n).to_f64() }) {
		Ok(table) => table.len()
		Err(_) => crash "unexpected Poisson table error"
	},
	measure: Bench.input(|n| { std_dev: n }),
	max_growth: Linear,
})

# Include the cost of compiling the wider support near the Poisson limit.
nb2_table_scenario : Target
nb2_table_scenario = Bench.scenario({
	name: "nb2-large-mean-table",
	setup: || 1e9,
	run: |mean| match Random.Advanced.Distributions.neg_bin_table({ mean, dispersion: 5e-10 }) {
		Ok(table) => table.len()
		Err(_) => crash "unexpected NB2 table error"
	},
})

advanced_distributions_quantiles_workload : Target
advanced_distributions_quantiles_workload = Bench.workload({
	name: "advanced-distributions-quantiles-list",
	cases: [200, 400, 800, 1600],
	setup: |n| {
		knots = [
			{ p: 0.1, value: 1.0 },
			{ p: 0.25, value: 2.0 },
			{ p: 0.5, value: 4.0 },
			{ p: 0.75, value: 8.0 },
			{ p: 0.9, value: 14.0 },
		]
		{ n, gen: unwrap_bench_gen(Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots, tails: Exponential })) }
	},
	run: |{ n, gen }| Random.step(Random.init({ seed: 42 }), Random.list(gen, n)).value,
	measure: Bench.input(|{ n, .. }| { count: n }),
	max_growth: Linear,
})

choice_weighted_by_categories_workload : Target
choice_weighted_by_categories_workload = Bench.workload({
	name: "choice-weighted-by-categories",
	cases: [16, 64, 256, 1024, 4096],
	setup: |k| {
		var $rest = List.with_capacity(if (k > 1) k - 1 else 0)
		for i in 1.U64..<k {
			$rest = $rest.append((i, (i % 7 + 1).to_f64()))
		}
		{ first: (0.U64, 1.0), rest: $rest, count: k }
	},
	run: |{ first, rest, .. }| {
		gen = unwrap_bench_gen(Random.choice_weighted(first, rest))
		Random.step(Random.init({ seed: 42 }), Random.list(gen, 500)).value
	},
	measure: Bench.input(
		|{ count, .. }| {
			count
		},
	),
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
	setup: || Random.Advanced.Xoshiro.seed(42),
	run: |initial| {
		var $state = initial
		var $trues = 0.U64
		for _ in 0.U64..<10_000 {
			{ value, state: $state } = Random.Advanced.Xoshiro.bool($state)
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
