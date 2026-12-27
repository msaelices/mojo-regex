# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.22.1, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, median of 3 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- Mojo matches bytes. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **25.25x**.
- **Mojo vs Rust** (76 benchmarks): faster in 66 (87%), slower in 10, equal in 0. Geometric mean **3.05x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 174.507 ns | 10.861 ns | 30.235 ns | **16.1x faster** | **2.8x faster** |
| alternation_quantifiers | 408.632 us | 34.185 us | 126.627 us | **12.0x faster** | **3.7x faster** |
| alternation_simple | 203.164 ns | 5.681 ns | 28.364 ns | **35.8x faster** | **5.0x faster** |
| anchor_start | 179.707 ns | 8.766 ns | 27.694 ns | **20.5x faster** | **3.2x faster** |
| complex_email | 15.957 us | 3.368 us | 6.261 us | **4.7x faster** | **1.9x faster** |
| complex_group_5_children | 352.794 ns | 38.995 ns | 96.295 ns | **9.0x faster** | **2.5x faster** |
| complex_number | 104.502 us | 7.968 us | 19.307 us | **13.1x faster** | **2.4x faster** |
| datetime_quantifiers | 117.494 us | 41.186 us | 65.441 us | **2.9x faster** | **1.6x faster** |
| deep_nested_groups_depth4 | 233.823 ns | 12.659 ns | 21.920 ns | **18.5x faster** | **1.7x faster** |
| dense_quantifiers | 194.258 us | 13.052 us | 19.263 us | **14.9x faster** | **1.5x faster** |
| dfa_digits_only | 1.274 ms | 138.228 us | 98.182 us | **9.2x faster** | 1.4x slower |
| dfa_dot_phone | 1.863 ms | 38.096 us | 41.644 us | **48.9x faster** | **1.1x faster** |
| dfa_paren_phone | 49.434 us | 10.534 us | 12.858 us | **4.7x faster** | **1.2x faster** |
| dfa_simple_phone | 1.185 ms | 23.136 us | 86.219 us | **51.2x faster** | **3.7x faster** |
| dual_quantifiers | 100.985 us | 26.808 us | 17.645 us | **3.8x faster** | 1.5x slower |
| flexible_datetime | 121.196 us | 22.935 us | 35.048 us | **5.3x faster** | **1.5x faster** |
| flexible_phone | 2.824 ms | 58.047 us | 168.653 us | **48.7x faster** | **2.9x faster** |
| group_alternation | 174.084 ns | 5.804 ns | 28.410 ns | **30.0x faster** | **4.9x faster** |
| grouped_quantifiers | 108.094 us | 5.343 us | 20.891 us | **20.2x faster** | **3.9x faster** |
| is_match_alphanumeric | 22.184 us | 3.292 ns | 19.462 ns | **6739.5x faster** | **5.9x faster** |
| is_match_digits | 17.362 us | 3.270 ns | 32.898 ns | **5308.9x faster** | **10.1x faster** |
| is_match_lowercase | 16.685 us | 3.263 ns | 19.464 ns | **5112.5x faster** | **6.0x faster** |
| is_match_predefined_digits | 28.712 us | 3.105 ns | 22.767 ns | **9245.6x faster** | **7.3x faster** |
| is_match_predefined_word | 56.472 us | 3.113 ns | 19.556 ns | **18138.4x faster** | **6.3x faster** |
| large_8_alternations | 418.946 ns | 48.714 ns | 82.467 ns | **8.6x faster** | **1.7x faster** |
| literal_heavy_alternation | 462.465 ns | 74.982 ns | 85.378 ns | **6.2x faster** | **1.1x faster** |
| literal_match_long | 5.964 us | 479.262 ns | 364.512 ns | **12.4x faster** | 1.3x slower |
| literal_match_short | 730.116 ns | 62.727 ns | 52.186 ns | **11.6x faster** | 1.2x slower |
| literal_prefix_long | 20.663 us | 1.064 us | 359.062 us | **19.4x faster** | **337.5x faster** |
| literal_prefix_short | 249.699 ns | 59.492 ns | 476.255 ns | **4.2x faster** | **8.0x faster** |
| match_all_digits | 1.343 ms | 3.348 us | 6.228 us | **401.0x faster** | **1.9x faster** |
| match_all_simple | 22.949 us | 4.992 us | 7.222 us | **4.6x faster** | **1.4x faster** |
| mixed_range_quantifiers | 164.083 us | 5.894 us | 5.605 us | **27.8x faster** | 1.1x slower |
| multi_format_phone | 6.678 ms | 64.478 us | 168.434 us | **103.6x faster** | **2.6x faster** |
| nanpa_findall | 31.282 us | 4.018 us | 11.834 us | **7.8x faster** | **2.9x faster** |
| nanpa_match_first | 246.137 ns | 16.036 ns | 33.778 ns | **15.3x faster** | **2.1x faster** |
| nanpa_search | 325.738 ns | 28.071 ns | 62.492 ns | **11.6x faster** | **2.2x faster** |
| national_phone_validation | 732.844 us | 26.457 us | 46.098 us | **27.7x faster** | **1.7x faster** |
| no_literal_baseline | 193.203 ns | 9.374 ns | 39.422 ns | **20.6x faster** | **4.2x faster** |
| optimize_extreme_quantifiers | 9.115 us | 67.934 ns | 181.534 ns | **134.2x faster** | **2.7x faster** |
| optimize_large_quantifiers | 6.785 us | 4.318 us | 800.320 ns | **1.6x faster** | 5.4x slower |
| optimize_multiple_quantifiers | 302.259 us | 16.557 us | 21.324 us | **18.3x faster** | **1.3x faster** |
| optimize_phone_quantifiers | 163.637 us | 23.586 us | 46.208 us | **6.9x faster** | **2.0x faster** |
| optimize_range_quantifier | 121.164 us | 12.972 us | 41.363 us | **9.3x faster** | **3.2x faster** |
| phone_validation | 377.246 ns | 20.262 ns | 36.197 ns | **18.6x faster** | **1.8x faster** |
| predefined_digits | 158.752 us | 254.077 ns | 15.650 us | **624.8x faster** | **61.6x faster** |
| predefined_word | 55.659 us | 21.877 us | 36.343 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 115.302 us | 7.067 us | 15.918 us | **16.3x faster** | **2.3x faster** |
| quantifier_one_or_more | 182.729 ns | 6.718 ns | 28.587 ns | **27.2x faster** | **4.3x faster** |
| quantifier_zero_or_more | 166.406 ns | 5.986 ns | 39.210 ns | **27.8x faster** | **6.6x faster** |
| quantifier_zero_or_one | 200.974 ns | 5.619 ns | 39.226 ns | **35.8x faster** | **7.0x faster** |
| range_alphanumeric | 24.546 us | 426.355 ns | 36.383 us | **57.6x faster** | **85.3x faster** |
| range_digits | 143.287 us | 266.225 ns | 457.829 ns | **538.2x faster** | **1.7x faster** |
| range_lowercase | 17.013 us | 207.724 ns | 38.299 us | **81.9x faster** | **184.4x faster** |
| range_quantifiers | 193.989 us | 15.395 us | 67.878 us | **12.6x faster** | **4.4x faster** |
| required_literal_short | 1.639 us | 157.704 ns | 7.344 us | **10.4x faster** | **46.6x faster** |
| simple_phone | 1.558 ms | 24.093 us | 116.100 us | **64.7x faster** | **4.8x faster** |
| single_quantifier_alpha | 131.002 us | 13.861 us | 40.077 us | **9.5x faster** | **2.9x faster** |
| single_quantifier_digits | 95.246 us | 21.648 us | 25.293 us | **4.4x faster** | **1.2x faster** |
| sparse_email_findall | 419.464 us | 884.339 ns | 1.258 us | **474.3x faster** | **1.4x faster** |
| sparse_flex_phone_findall | 852.413 us | 1.180 us | 30.920 us | **722.6x faster** | **26.2x faster** |
| sparse_phone_findall | 525.214 us | 1.613 us | 2.086 us | **325.6x faster** | **1.3x faster** |
| sparse_phone_search | 25.389 us | 2.688 us | 1.046 us | **9.4x faster** | 2.6x slower |
| sub_char_class | 1.389 ms | 132.569 us | 285.578 us | **10.5x faster** | **2.2x faster** |
| sub_digits | 1.144 ms | 96.884 us | 120.915 us | **11.8x faster** | **1.2x faster** |
| sub_group_date_fmt | 95.086 us | 12.368 us | 37.605 us | **7.7x faster** | **3.0x faster** |
| sub_group_phone_fmt | 122.772 us | 15.259 us | 55.722 us | **8.0x faster** | **3.7x faster** |
| sub_group_word_swap | 70.997 us | 57.007 us | 39.351 us | **1.2x faster** | 1.4x slower |
| sub_limited_count | 28.071 us | 10.622 us | 7.451 us | **2.6x faster** | 1.4x slower |
| sub_literal | 5.979 us | 2.547 us | 1.523 us | **2.3x faster** | 1.7x slower |
| sub_whitespace | 118.478 us | 17.949 us | 38.918 us | **6.6x faster** | **2.2x faster** |
| toll_free_complex | 38.990 us | 7.825 us | 32.180 us | **5.0x faster** | **4.1x faster** |
| toll_free_simple | 75.388 us | 8.925 us | 52.144 us | **8.4x faster** | **5.8x faster** |
| triple_quantifiers | 96.117 us | 5.366 us | 12.892 us | **17.9x faster** | **2.4x faster** |
| ultra_dense_quantifiers | 276.728 us | 37.916 us | 42.146 us | **7.3x faster** | **1.1x faster** |
| wildcard_match_any | 3.315 us | 188.518 ns | 36.637 us | **17.6x faster** | **194.3x faster** |
