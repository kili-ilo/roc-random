import "answers.jsonl" as data : Str

Answers :: [].{
	Count : { n : U64, p : F64 }
	Case : [
		Contract({ api : Str, input : Str, expected : Str }),
		PcgBound({ seed : U32, bits : U8, hi : U64, value : U64, steps : U32 }),
		PcgStream({ seed : U64, stream : U64, skip : U64, value : U64 }),
		Custom({ knots : List({ p : F64, value : F64 }), log_scale : Bool, exponential : Bool, bounded : Bool, u : F64, x : F64 }),
		Normal({ u : F64, upper : F64, lower : F64, mixed : F64, log_upper : F64 }),
		Truncated({ u : F64, triangle : F64, exponential : F64 }),
		Pert({ mode : F64, lambda : F64, u : F64, x : F64 }),
		PertTail({ lo : F64, mode : F64, hi : F64, lambda : F64, cut : F64, u : F64, x : F64, p : F64 }),
		IncBeta({ a : F64, b : F64, x : F64, p : F64 }),
		Poisson(Count),
		Binomial(Count),
		NegBin(Count),
		PoissonQ({ lambda : F64, u : F64, n : U64 }),
		BinomialQ({ trials : U64, probability : F64, u : F64, n : U64 }),
		NegBinQ({ mean : F64, dispersion : F64, u : F64, n : U64 }),
	]

	parse : Str -> Try(Case, _)
	parse = |line| Json.parse(line)

	cached = data.trim().split_on("\n").map(
		|line| match parse(line) {
			Ok(row) => row
			Err(e) => crash Str.inspect((line, e))
		},
	)
}
