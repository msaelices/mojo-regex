# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.29.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, best of 10 alternating rounds, in two runs. The three run the same operation, pattern and text, and get the same number of matches.
- `\w` knows about all letters in the three. `\d` is ASCII in Mojo, but not in `re` and `regex`, which run with their defaults. With ASCII classes Rust is faster at both.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **25.35x**.
- **Mojo vs Rust** (76 benchmarks): faster in 69 (91%), slower in 6, equal in 1. Geometric mean **3.11x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 168.627 ns | 9.546 ns | 28.250 ns | **17.7x faster** | **3.0x faster** |
| alternation_quantifiers | 387.631 us | 30.702 us | 70.327 us | **12.6x faster** | **2.3x faster** |
| alternation_simple | 175.758 ns | 5.943 ns | 26.638 ns | **29.6x faster** | **4.5x faster** |
| anchor_start | 168.321 ns | 7.807 ns | 26.642 ns | **21.6x faster** | **3.4x faster** |
| complex_email | 14.622 us | 2.981 us | 5.874 us | **4.9x faster** | **2.0x faster** |
| complex_group_5_children | 325.144 ns | 38.553 ns | 81.964 ns | **8.4x faster** | **2.1x faster** |
| complex_number | 99.844 us | 6.934 us | 19.243 us | **14.4x faster** | **2.8x faster** |
| datetime_quantifiers | 93.155 us | 21.069 us | 62.961 us | **4.4x faster** | **3.0x faster** |
| deep_nested_groups_depth4 | 222.645 ns | 11.470 ns | 21.076 ns | **19.4x faster** | **1.8x faster** |
| dense_quantifiers | 180.562 us | 12.523 us | 18.885 us | **14.4x faster** | **1.5x faster** |
| dfa_digits_only | 1.091 ms | 29.879 us | 93.002 us | **36.5x faster** | **3.1x faster** |
| dfa_dot_phone | 1.097 ms | 35.418 us | 39.327 us | **31.0x faster** | **1.1x faster** |
| dfa_paren_phone | 46.234 us | 9.191 us | 12.308 us | **5.0x faster** | **1.3x faster** |
| dfa_simple_phone | 1.091 ms | 21.149 us | 85.199 us | **51.6x faster** | **4.0x faster** |
| dual_quantifiers | 96.569 us | 24.841 us | 16.635 us | **3.9x faster** | 1.5x slower |
| flexible_datetime | 113.068 us | 18.053 us | 34.153 us | **6.3x faster** | **1.9x faster** |
| flexible_phone | 1.767 ms | 59.737 us | 166.909 us | **29.6x faster** | **2.8x faster** |
| group_alternation | 159.657 ns | 5.947 ns | 26.616 ns | **26.8x faster** | **4.5x faster** |
| grouped_quantifiers | 100.575 us | 5.620 us | 12.060 us | **17.9x faster** | **2.1x faster** |
| is_match_alphanumeric | 20.955 us | 2.319 ns | 18.610 ns | **9036.6x faster** | **8.0x faster** |
| is_match_digits | 15.794 us | 2.320 ns | 18.563 ns | **6807.2x faster** | **8.0x faster** |
| is_match_lowercase | 15.656 us | 2.321 ns | 18.599 ns | **6746.1x faster** | **8.0x faster** |
| is_match_predefined_digits | 25.849 us | 2.319 ns | 18.641 ns | **11145.6x faster** | **8.0x faster** |
| is_match_predefined_word | 51.874 us | 3.053 ns | 18.651 ns | **16989.8x faster** | **6.1x faster** |
| large_8_alternations | 383.278 ns | 52.828 ns | 70.458 ns | **7.3x faster** | **1.3x faster** |
| literal_heavy_alternation | 439.121 ns | 89.982 ns | 81.275 ns | **4.9x faster** | 1.1x slower |
| literal_match_long | 5.934 us | 429.665 ns | 335.594 ns | **13.8x faster** | 1.3x slower |
| literal_match_short | 711.266 ns | 53.798 ns | 46.138 ns | **13.2x faster** | 1.2x slower |
| literal_prefix_long | 18.919 us | 1.292 us | 337.572 us | **14.6x faster** | **261.3x faster** |
| literal_prefix_short | 230.224 ns | 57.520 ns | 395.803 ns | **4.0x faster** | **6.9x faster** |
| match_all_digits | 1.235 ms | 4.397 us | 5.361 us | **281.0x faster** | **1.2x faster** |
| match_all_simple | 19.965 us | 4.000 us | 6.103 us | **5.0x faster** | **1.5x faster** |
| mixed_range_quantifiers | 88.692 us | 4.938 us | 5.329 us | **18.0x faster** | **1.1x faster** |
| multi_format_phone | 4.291 ms | 71.670 us | 161.798 us | **59.9x faster** | **2.3x faster** |
| nanpa_findall | 27.872 us | 4.231 us | 11.512 us | **6.6x faster** | **2.7x faster** |
| nanpa_match_first | 214.093 ns | 15.728 ns | 33.585 ns | **13.6x faster** | **2.1x faster** |
| nanpa_search | 289.025 ns | 25.235 ns | 59.297 ns | **11.5x faster** | **2.3x faster** |
| national_phone_validation | 682.334 us | 30.917 us | 45.389 us | **22.1x faster** | **1.5x faster** |
| no_literal_baseline | 190.345 ns | 8.919 ns | 39.020 ns | **21.3x faster** | **4.4x faster** |
| optimize_extreme_quantifiers | 8.823 us | 60.364 ns | 167.351 ns | **146.2x faster** | **2.8x faster** |
| optimize_large_quantifiers | 6.300 us | 706.254 ns | 743.030 ns | **8.9x faster** | **1.1x faster** |
| optimize_multiple_quantifiers | 280.902 us | 16.920 us | 19.764 us | **16.6x faster** | **1.2x faster** |
| optimize_phone_quantifiers | 153.757 us | 18.790 us | 42.404 us | **8.2x faster** | **2.3x faster** |
| optimize_range_quantifier | 117.083 us | 11.947 us | 38.396 us | **9.8x faster** | **3.2x faster** |
| phone_validation | 345.419 ns | 20.264 ns | 35.821 ns | **17.0x faster** | **1.8x faster** |
| predefined_digits | 131.709 us | 246.578 ns | 15.572 us | **534.1x faster** | **63.2x faster** |
| predefined_word | 51.223 us | 20.433 us | 35.304 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 99.692 us | 7.274 us | 9.002 us | **13.7x faster** | **1.2x faster** |
| quantifier_one_or_more | 175.838 ns | 7.276 ns | 26.092 ns | **24.2x faster** | **3.6x faster** |
| quantifier_zero_or_more | 163.243 ns | 5.954 ns | 35.807 ns | **27.4x faster** | **6.0x faster** |
| quantifier_zero_or_one | 175.907 ns | 5.906 ns | 35.832 ns | **29.8x faster** | **6.1x faster** |
| range_alphanumeric | 20.850 us | 421.031 ns | 35.712 us | **49.5x faster** | **84.8x faster** |
| range_digits | 125.238 us | 246.296 ns | 432.164 ns | **508.5x faster** | **1.8x faster** |
| range_lowercase | 15.577 us | 195.466 ns | 35.259 us | **79.7x faster** | **180.4x faster** |
| range_quantifiers | 106.549 us | 13.450 us | 38.106 us | **7.9x faster** | **2.8x faster** |
| required_literal_short | 1.576 us | 147.864 ns | 6.971 us | **10.7x faster** | **47.1x faster** |
| simple_phone | 1.052 ms | 21.131 us | 115.736 us | **49.8x faster** | **5.5x faster** |
| single_quantifier_alpha | 126.712 us | 12.140 us | 37.565 us | **10.4x faster** | **3.1x faster** |
| single_quantifier_digits | 92.478 us | 21.462 us | 23.669 us | **4.3x faster** | **1.1x faster** |
| sparse_email_findall | 383.485 us | 792.653 ns | 1.173 us | **483.8x faster** | **1.5x faster** |
| sparse_flex_phone_findall | 450.575 us | 1.160 us | 29.236 us | **388.4x faster** | **25.2x faster** |
| sparse_phone_findall | 480.654 us | 1.450 us | 2.000 us | **331.4x faster** | **1.4x faster** |
| sparse_phone_search | 23.173 us | 999.905 ns | 1.008 us | **23.2x faster** | ~equal |
| sub_char_class | 1.274 ms | 123.651 us | 279.496 us | **10.3x faster** | **2.3x faster** |
| sub_digits | 1.082 ms | 106.342 us | 118.684 us | **10.2x faster** | **1.1x faster** |
| sub_group_date_fmt | 88.179 us | 12.956 us | 37.608 us | **6.8x faster** | **2.9x faster** |
| sub_group_phone_fmt | 119.093 us | 16.140 us | 55.072 us | **7.4x faster** | **3.4x faster** |
| sub_group_word_swap | 65.766 us | 30.294 us | 37.036 us | **2.2x faster** | **1.2x faster** |
| sub_limited_count | 26.115 us | 10.600 us | 6.988 us | **2.5x faster** | 1.5x slower |
| sub_literal | 5.672 us | 2.280 us | 1.440 us | **2.5x faster** | 1.6x slower |
| sub_whitespace | 94.512 us | 16.664 us | 36.325 us | **5.7x faster** | **2.2x faster** |
| toll_free_complex | 35.796 us | 7.428 us | 15.614 us | **4.8x faster** | **2.1x faster** |
| toll_free_simple | 66.897 us | 7.482 us | 26.970 us | **8.9x faster** | **3.6x faster** |
| triple_quantifiers | 90.025 us | 5.614 us | 12.111 us | **16.0x faster** | **2.2x faster** |
| ultra_dense_quantifiers | 263.753 us | 34.666 us | 40.755 us | **7.6x faster** | **1.2x faster** |
| wildcard_match_any | 3.270 us | 182.164 ns | 35.433 us | **17.9x faster** | **194.5x faster** |
