app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random
import rand.Random.Advanced.Distributions

# Everyday distributions live directly on `Random`.
# Specialized distributions (`pert`, `neg_bin`, `quantiles`), compiled count
# tables, and direct CDF/quantile evaluators live on `Random.Advanced.Distributions`.
main! = |_args| {
	state = Random.init({ seed: 2026 })

	latency_ms = Random.normal({ mean: 50.0, std_dev: 8.0, bounds: Above(0.0) })?
	arrivals = Random.poisson({ lambda: 3.5 })?
	heads = Random.binomial({ trials: 10, probability: 0.5 })?
	estimate = Distributions.pert(Random.unit_open_f64, { lo: 2.0, mode: 4.0, hi: 12.0 })?

	sample_gen = {
		latency_ms,
		arrivals,
		heads,
		estimate,
	}.Random

	{ value: sample, .. } = Random.step(state, sample_gen)
	echo!("Sample: ${Str.inspect(sample)}\n")
	Ok({})
}

expect {
	state = Random.init({ seed: 2026 })
	latency_ms = Random.normal({ mean: 50.0, std_dev: 8.0, bounds: Above(0.0) })?
	arrivals = Random.poisson({ lambda: 3.5 })?
	heads = Random.binomial({ trials: 10, probability: 0.5 })?
	estimate = Distributions.pert(Random.unit_open_f64, { lo: 2.0, mode: 4.0, hi: 12.0 })?

	sample = Random.step(state, { latency_ms, arrivals, heads, estimate }.Random).value

	sample.latency_ms > 0.0
		and sample.latency_ms.is_finite()
		and sample.heads <= 10
		and sample.estimate >= 2.0
		and sample.estimate <= 12.0
}
