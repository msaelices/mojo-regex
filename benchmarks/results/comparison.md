# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.23.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, median of 3 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- Mojo matches bytes. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **24.20x**.
- **Mojo vs Rust** (76 benchmarks): faster in 66 (87%), slower in 10, equal in 0. Geometric mean **2.93x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 172.913 ns | 10.733 ns | 27.518 ns | **16.1x faster** | **2.6x faster** |
| alternation_quantifiers | 409.570 us | 30.133 us | 69.309 us | **13.6x faster** | **2.3x faster** |
| alternation_simple | 182.974 ns | 5.646 ns | 28.226 ns | **32.4x faster** | **5.0x faster** |
| anchor_start | 177.538 ns | 8.300 ns | 28.760 ns | **21.4x faster** | **3.5x faster** |
| complex_email | 15.697 us | 3.255 us | 5.765 us | **4.8x faster** | **1.8x faster** |
| complex_group_5_children | 325.459 ns | 35.152 ns | 84.881 ns | **9.3x faster** | **2.4x faster** |
| complex_number | 105.878 us | 7.652 us | 20.179 us | **13.8x faster** | **2.6x faster** |
| datetime_quantifiers | 99.438 us | 38.496 us | 60.567 us | **2.6x faster** | **1.6x faster** |
| deep_nested_groups_depth4 | 228.453 ns | 12.195 ns | 23.092 ns | **18.7x faster** | **1.9x faster** |
| dense_quantifiers | 180.693 us | 12.475 us | 18.343 us | **14.5x faster** | **1.5x faster** |
| dfa_digits_only | 1.149 ms | 109.221 us | 90.028 us | **10.5x faster** | 1.2x slower |
| dfa_dot_phone | 1.090 ms | 36.133 us | 38.722 us | **30.2x faster** | **1.1x faster** |
| dfa_paren_phone | 45.577 us | 9.761 us | 12.129 us | **4.7x faster** | **1.2x faster** |
| dfa_simple_phone | 1.101 ms | 23.323 us | 83.049 us | **47.2x faster** | **3.6x faster** |
| dual_quantifiers | 94.225 us | 22.364 us | 16.525 us | **4.2x faster** | 1.4x slower |
| flexible_datetime | 120.273 us | 21.780 us | 33.127 us | **5.5x faster** | **1.5x faster** |
| flexible_phone | 1.876 ms | 57.197 us | 162.238 us | **32.8x faster** | **2.8x faster** |
| group_alternation | 163.788 ns | 5.622 ns | 26.068 ns | **29.1x faster** | **4.6x faster** |
| grouped_quantifiers | 107.080 us | 5.177 us | 11.756 us | **20.7x faster** | **2.3x faster** |
| is_match_alphanumeric | 20.464 us | 2.576 ns | 18.261 ns | **7943.6x faster** | **7.1x faster** |
| is_match_digits | 15.834 us | 2.576 ns | 18.234 ns | **6146.3x faster** | **7.1x faster** |
| is_match_lowercase | 15.650 us | 2.577 ns | 18.386 ns | **6073.7x faster** | **7.1x faster** |
| is_match_predefined_digits | 25.998 us | 2.518 ns | 18.132 ns | **10326.2x faster** | **7.2x faster** |
| is_match_predefined_word | 51.121 us | 2.526 ns | 18.387 ns | **20241.8x faster** | **7.3x faster** |
| large_8_alternations | 380.778 ns | 42.639 ns | 70.962 ns | **8.9x faster** | **1.7x faster** |
| literal_heavy_alternation | 455.492 ns | 72.677 ns | 83.364 ns | **6.3x faster** | **1.1x faster** |
| literal_match_long | 5.918 us | 422.990 ns | 362.366 ns | **14.0x faster** | 1.2x slower |
| literal_match_short | 713.060 ns | 58.806 ns | 49.486 ns | **12.1x faster** | 1.2x slower |
| literal_prefix_long | 19.388 us | 1.479 us | 336.978 us | **13.1x faster** | **227.8x faster** |
| literal_prefix_short | 237.661 ns | 57.026 ns | 388.228 ns | **4.2x faster** | **6.8x faster** |
| match_all_digits | 1.253 ms | 3.084 us | 5.480 us | **406.3x faster** | **1.8x faster** |
| match_all_simple | 19.853 us | 5.941 us | 6.316 us | **3.3x faster** | **1.1x faster** |
| mixed_range_quantifiers | 89.537 us | 5.833 us | 5.306 us | **15.3x faster** | 1.1x slower |
| multi_format_phone | 4.205 ms | 66.213 us | 163.996 us | **63.5x faster** | **2.5x faster** |
| nanpa_findall | 29.915 us | 4.074 us | 15.611 us | **7.3x faster** | **3.8x faster** |
| nanpa_match_first | 229.800 ns | 15.435 ns | 36.108 ns | **14.9x faster** | **2.3x faster** |
| nanpa_search | 301.938 ns | 26.252 ns | 61.045 ns | **11.5x faster** | **2.3x faster** |
| national_phone_validation | 701.263 us | 26.382 us | 45.067 us | **26.6x faster** | **1.7x faster** |
| no_literal_baseline | 191.544 ns | 9.299 ns | 38.724 ns | **20.6x faster** | **4.2x faster** |
| optimize_extreme_quantifiers | 8.722 us | 57.443 ns | 174.247 ns | **151.8x faster** | **3.0x faster** |
| optimize_large_quantifiers | 6.443 us | 3.601 us | 741.278 ns | **1.8x faster** | 4.9x slower |
| optimize_multiple_quantifiers | 294.109 us | 15.549 us | 19.403 us | **18.9x faster** | **1.2x faster** |
| optimize_phone_quantifiers | 162.582 us | 22.671 us | 42.887 us | **7.2x faster** | **1.9x faster** |
| optimize_range_quantifier | 115.027 us | 9.601 us | 37.295 us | **12.0x faster** | **3.9x faster** |
| phone_validation | 345.221 ns | 19.377 ns | 35.002 ns | **17.8x faster** | **1.8x faster** |
| predefined_digits | 137.349 us | 304.466 ns | 16.416 us | **451.1x faster** | **53.9x faster** |
| predefined_word | 52.578 us | 20.186 us | 35.294 us | **2.6x faster** | **1.7x faster** |
| quad_quantifiers | 106.281 us | 6.545 us | 8.702 us | **16.2x faster** | **1.3x faster** |
| quantifier_one_or_more | 186.370 ns | 7.057 ns | 26.632 ns | **26.4x faster** | **3.8x faster** |
| quantifier_zero_or_more | 164.370 ns | 5.744 ns | 35.926 ns | **28.6x faster** | **6.3x faster** |
| quantifier_zero_or_one | 186.761 ns | 5.592 ns | 35.839 ns | **33.4x faster** | **6.4x faster** |
| range_alphanumeric | 22.069 us | 424.379 ns | 36.230 us | **52.0x faster** | **85.4x faster** |
| range_digits | 129.058 us | 304.214 ns | 441.372 ns | **424.2x faster** | **1.5x faster** |
| range_lowercase | 15.749 us | 198.443 ns | 36.130 us | **79.4x faster** | **182.1x faster** |
| range_quantifiers | 107.730 us | 14.193 us | 38.260 us | **7.6x faster** | **2.7x faster** |
| required_literal_short | 1.598 us | 147.292 ns | 6.957 us | **10.8x faster** | **47.2x faster** |
| simple_phone | 1.107 ms | 22.353 us | 121.197 us | **49.5x faster** | **5.4x faster** |
| single_quantifier_alpha | 125.742 us | 10.777 us | 39.477 us | **11.7x faster** | **3.7x faster** |
| single_quantifier_digits | 96.288 us | 15.844 us | 25.134 us | **6.1x faster** | **1.6x faster** |
| sparse_email_findall | 380.635 us | 815.888 ns | 1.151 us | **466.5x faster** | **1.4x faster** |
| sparse_flex_phone_findall | 449.467 us | 1.122 us | 30.775 us | **400.6x faster** | **27.4x faster** |
| sparse_phone_findall | 483.771 us | 1.508 us | 1.935 us | **320.7x faster** | **1.3x faster** |
| sparse_phone_search | 23.092 us | 2.546 us | 1.036 us | **9.1x faster** | 2.5x slower |
| sub_char_class | 1.254 ms | 129.075 us | 273.209 us | **9.7x faster** | **2.1x faster** |
| sub_digits | 1.060 ms | 92.249 us | 117.725 us | **11.5x faster** | **1.3x faster** |
| sub_group_date_fmt | 86.407 us | 11.951 us | 36.605 us | **7.2x faster** | **3.1x faster** |
| sub_group_phone_fmt | 116.848 us | 15.653 us | 55.070 us | **7.5x faster** | **3.5x faster** |
| sub_group_word_swap | 65.826 us | 54.377 us | 36.359 us | **1.2x faster** | 1.5x slower |
| sub_limited_count | 25.406 us | 10.453 us | 6.840 us | **2.4x faster** | 1.5x slower |
| sub_literal | 5.558 us | 2.240 us | 1.431 us | **2.5x faster** | 1.6x slower |
| sub_whitespace | 95.655 us | 17.311 us | 35.809 us | **5.5x faster** | **2.1x faster** |
| toll_free_complex | 36.224 us | 7.396 us | 15.880 us | **4.9x faster** | **2.1x faster** |
| toll_free_simple | 64.315 us | 8.781 us | 26.532 us | **7.3x faster** | **3.0x faster** |
| triple_quantifiers | 95.423 us | 5.054 us | 11.779 us | **18.9x faster** | **2.3x faster** |
| ultra_dense_quantifiers | 268.693 us | 35.791 us | 39.705 us | **7.5x faster** | **1.1x faster** |
| wildcard_match_any | 3.270 us | 177.808 ns | 35.262 us | **18.4x faster** | **198.3x faster** |
