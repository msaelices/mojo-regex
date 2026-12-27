//! Rust `regex` benchmarks over the cases of the Python and Mojo benchmarks.
//!
//! Usage: bench_engine CASES OUTPUT. CASES comes from
//! `python3 benchmarks/python/bench_engine.py --dump-cases=CASES`, so the
//! pattern, the text and the operation of each benchmark are always the same.

use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::hint::black_box;
use std::time::Instant;

const MIN_SAMPLE_NS: u128 = 1_000_000;
const TARGET_RUNTIME_NS: u128 = 500_000_000;

#[derive(Deserialize)]
struct Case {
    name: String,
    op: String,
    pattern: String,
    text: String,
    repl: String,
    /// What Python gets: the number of matches, or the length after `sub`.
    expected: usize,
}

#[derive(Serialize)]
struct Timing {
    time_ns: f64,
    time_ms: f64,
    iterations: u64,
}

#[derive(Serialize)]
struct Results {
    engine: String,
    results: BTreeMap<String, Timing>,
}

/// Return the median time per call, in samples of at least MIN_SAMPLE_NS.
fn measure(mut f: impl FnMut() -> usize) -> Timing {
    let mut sample = |calls: u64| {
        let start = Instant::now();
        for _ in 0..calls {
            black_box(f());
        }
        start.elapsed().as_nanos()
    };
    sample(10);
    let mut calls = 1;
    while sample(calls) < MIN_SAMPLE_NS {
        calls *= 2;
    }

    let mut times = Vec::new();
    let mut total = 0;
    while total < TARGET_RUNTIME_NS {
        let elapsed = sample(calls);
        total += elapsed;
        times.push(elapsed as f64 / calls as f64);
    }
    times.sort_by(f64::total_cmp);
    let median = times[times.len() / 2];
    Timing {
        time_ns: median,
        time_ms: median / 1e6,
        iterations: calls * times.len() as u64,
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    let cases: Vec<Case> = serde_json::from_str(&std::fs::read_to_string(&args[1])?)?;
    let mut results = BTreeMap::new();

    for case in &cases {
        let text = case.text.as_str();
        // Mojo's `match_first` and Python's `match` only try position 0
        let anchored = case.op == "match_first" || case.op == "is_match";
        let regex = if anchored {
            Regex::new(&format!(r"\A(?:{})", case.pattern))?
        } else {
            Regex::new(&case.pattern)?
        };
        let run: Box<dyn Fn() -> usize> = match case.op.as_str() {
            "match_first" | "search" => {
                Box::new(|| black_box(regex.find(black_box(text))).is_some() as usize)
            }
            "is_match" => Box::new(|| regex.is_match(black_box(text)) as usize),
            "findall" => {
                Box::new(|| black_box(regex.find_iter(black_box(text)).collect::<Vec<_>>()).len())
            }
            "sub" => Box::new(|| {
                black_box(regex.replace_all(black_box(text), case.repl.as_str())).len()
            }),
            op => return Err(format!("unknown operation {op}").into()),
        };
        if run() != case.expected {
            return Err(format!("{}: got {}, not {}", case.name, run(), case.expected).into());
        }
        let timing = measure(run);
        println!("| {:<30} | {:>14.3} ns |", case.name, timing.time_ns);
        results.insert(case.name.clone(), timing);
    }

    let output = Results {
        engine: "rust".into(),
        results,
    };
    std::fs::write(&args[2], serde_json::to_string_pretty(&output)?)?;
    Ok(())
}
