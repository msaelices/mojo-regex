# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.25.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, best of 5 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- In Mojo `\d` and `\w` are ASCII. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **24.62x**.
- **Mojo vs Rust** (76 benchmarks): faster in 65 (86%), slower in 9, equal in 2. Geometric mean **2.98x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 172.788 ns | 10.340 ns | 28.339 ns | **16.7x faster** | **2.7x faster** |
| alternation_quantifiers | 393.898 us | 33.181 us | 70.712 us | **11.9x faster** | **2.1x faster** |
| alternation_simple | 175.264 ns | 5.220 ns | 26.776 ns | **33.6x faster** | **5.1x faster** |
| anchor_start | 167.800 ns | 7.800 ns | 27.351 ns | **21.5x faster** | **3.5x faster** |
| complex_email | 15.044 us | 2.978 us | 5.901 us | **5.1x faster** | **2.0x faster** |
| complex_group_5_children | 326.655 ns | 37.073 ns | 82.366 ns | **8.8x faster** | **2.2x faster** |
| complex_number | 102.475 us | 6.945 us | 19.260 us | **14.8x faster** | **2.8x faster** |
| datetime_quantifiers | 96.018 us | 20.979 us | 61.766 us | **4.6x faster** | **2.9x faster** |
| deep_nested_groups_depth4 | 224.328 ns | 11.443 ns | 21.397 ns | **19.6x faster** | **1.9x faster** |
| dense_quantifiers | 184.263 us | 12.202 us | 18.946 us | **15.1x faster** | **1.6x faster** |
| dfa_digits_only | 1.136 ms | 112.294 us | 92.838 us | **10.1x faster** | 1.2x slower |
| dfa_dot_phone | 1.124 ms | 35.899 us | 39.461 us | **31.3x faster** | **1.1x faster** |
| dfa_paren_phone | 46.763 us | 9.169 us | 12.279 us | **5.1x faster** | **1.3x faster** |
| dfa_simple_phone | 1.101 ms | 20.705 us | 85.683 us | **53.2x faster** | **4.1x faster** |
| dual_quantifiers | 99.748 us | 23.478 us | 16.641 us | **4.2x faster** | 1.4x slower |
| flexible_datetime | 115.738 us | 18.065 us | 34.240 us | **6.4x faster** | **1.9x faster** |
| flexible_phone | 1.817 ms | 64.838 us | 166.127 us | **28.0x faster** | **2.6x faster** |
| group_alternation | 165.342 ns | 5.208 ns | 26.881 ns | **31.7x faster** | **5.2x faster** |
| grouped_quantifiers | 103.246 us | 6.067 us | 12.187 us | **17.0x faster** | **2.0x faster** |
| is_match_alphanumeric | 21.162 us | 2.843 ns | 18.687 ns | **7444.4x faster** | **6.6x faster** |
| is_match_digits | 15.944 us | 2.845 ns | 18.638 ns | **5605.0x faster** | **6.6x faster** |
| is_match_lowercase | 16.006 us | 2.843 ns | 18.685 ns | **5630.3x faster** | **6.6x faster** |
| is_match_predefined_digits | 26.490 us | 2.846 ns | 18.846 ns | **9307.4x faster** | **6.6x faster** |
| is_match_predefined_word | 53.072 us | 2.842 ns | 18.694 ns | **18674.5x faster** | **6.6x faster** |
| large_8_alternations | 391.540 ns | 53.628 ns | 72.390 ns | **7.3x faster** | **1.3x faster** |
| literal_heavy_alternation | 453.090 ns | 85.260 ns | 79.365 ns | **5.3x faster** | 1.1x slower |
| literal_match_long | 5.987 us | 515.645 ns | 345.923 ns | **11.6x faster** | 1.5x slower |
| literal_match_short | 732.042 ns | 63.979 ns | 47.094 ns | **11.4x faster** | 1.4x slower |
| literal_prefix_long | 19.911 us | 1.326 us | 338.660 us | **15.0x faster** | **255.3x faster** |
| literal_prefix_short | 235.835 ns | 56.647 ns | 396.851 ns | **4.2x faster** | **7.0x faster** |
| match_all_digits | 1.272 ms | 3.169 us | 5.553 us | **401.3x faster** | **1.8x faster** |
| match_all_simple | 20.315 us | 4.374 us | 6.416 us | **4.6x faster** | **1.5x faster** |
| mixed_range_quantifiers | 92.129 us | 5.249 us | 5.415 us | **17.6x faster** | ~equal |
| multi_format_phone | 4.291 ms | 75.852 us | 162.181 us | **56.6x faster** | **2.1x faster** |
| nanpa_findall | 30.332 us | 3.930 us | 11.268 us | **7.7x faster** | **2.9x faster** |
| nanpa_match_first | 239.474 ns | 16.239 ns | 33.808 ns | **14.7x faster** | **2.1x faster** |
| nanpa_search | 303.150 ns | 24.661 ns | 59.252 ns | **12.3x faster** | **2.4x faster** |
| national_phone_validation | 703.646 us | 26.971 us | 45.082 us | **26.1x faster** | **1.7x faster** |
| no_literal_baseline | 192.668 ns | 9.236 ns | 39.079 ns | **20.9x faster** | **4.2x faster** |
| optimize_extreme_quantifiers | 8.985 us | 67.083 ns | 167.992 ns | **133.9x faster** | **2.5x faster** |
| optimize_large_quantifiers | 6.467 us | 3.625 us | 746.767 ns | **1.8x faster** | 4.9x slower |
| optimize_multiple_quantifiers | 297.406 us | 15.569 us | 19.886 us | **19.1x faster** | **1.3x faster** |
| optimize_phone_quantifiers | 157.953 us | 18.339 us | 42.538 us | **8.6x faster** | **2.3x faster** |
| optimize_range_quantifier | 119.227 us | 9.326 us | 38.429 us | **12.8x faster** | **4.1x faster** |
| phone_validation | 353.412 ns | 20.052 ns | 35.870 ns | **17.6x faster** | **1.8x faster** |
| predefined_digits | 132.444 us | 248.539 ns | 15.641 us | **532.9x faster** | **62.9x faster** |
| predefined_word | 52.502 us | 20.798 us | 36.332 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 102.027 us | 7.777 us | 8.972 us | **13.1x faster** | **1.2x faster** |
| quantifier_one_or_more | 176.842 ns | 7.252 ns | 26.763 ns | **24.4x faster** | **3.7x faster** |
| quantifier_zero_or_more | 167.346 ns | 5.206 ns | 36.784 ns | **32.1x faster** | **7.1x faster** |
| quantifier_zero_or_one | 177.549 ns | 5.204 ns | 36.829 ns | **34.1x faster** | **7.1x faster** |
| range_alphanumeric | 21.148 us | 422.713 ns | 36.321 us | **50.0x faster** | **85.9x faster** |
| range_digits | 126.355 us | 248.544 ns | 447.958 ns | **508.4x faster** | **1.8x faster** |
| range_lowercase | 15.909 us | 196.612 ns | 36.272 us | **80.9x faster** | **184.5x faster** |
| range_quantifiers | 108.950 us | 13.558 us | 38.195 us | **8.0x faster** | **2.8x faster** |
| required_literal_short | 1.626 us | 148.969 ns | 7.163 us | **10.9x faster** | **48.1x faster** |
| simple_phone | 1.086 ms | 20.681 us | 115.953 us | **52.5x faster** | **5.6x faster** |
| single_quantifier_alpha | 130.725 us | 11.375 us | 37.804 us | **11.5x faster** | **3.3x faster** |
| single_quantifier_digits | 92.938 us | 19.437 us | 24.389 us | **4.8x faster** | **1.3x faster** |
| sparse_email_findall | 395.909 us | 887.454 ns | 1.186 us | **446.1x faster** | **1.3x faster** |
| sparse_flex_phone_findall | 456.724 us | 1.191 us | 29.336 us | **383.4x faster** | **24.6x faster** |
| sparse_phone_findall | 491.361 us | 1.643 us | 1.993 us | **299.2x faster** | **1.2x faster** |
| sparse_phone_search | 23.807 us | 2.533 us | 1.042 us | **9.4x faster** | 2.4x slower |
| sub_char_class | 1.306 ms | 123.472 us | 281.623 us | **10.6x faster** | **2.3x faster** |
| sub_digits | 1.090 ms | 99.739 us | 119.242 us | **10.9x faster** | **1.2x faster** |
| sub_group_date_fmt | 89.509 us | 11.968 us | 37.611 us | **7.5x faster** | **3.1x faster** |
| sub_group_phone_fmt | 120.372 us | 15.753 us | 55.549 us | **7.6x faster** | **3.5x faster** |
| sub_group_word_swap | 67.844 us | 37.113 us | 37.439 us | **1.8x faster** | ~equal |
| sub_limited_count | 26.163 us | 10.000 us | 7.013 us | **2.6x faster** | 1.4x slower |
| sub_literal | 5.634 us | 2.185 us | 1.453 us | **2.6x faster** | 1.5x slower |
| sub_whitespace | 96.690 us | 14.178 us | 36.797 us | **6.8x faster** | **2.6x faster** |
| toll_free_complex | 36.790 us | 6.679 us | 16.089 us | **5.5x faster** | **2.4x faster** |
| toll_free_simple | 68.259 us | 7.246 us | 27.205 us | **9.4x faster** | **3.8x faster** |
| triple_quantifiers | 92.257 us | 6.048 us | 12.188 us | **15.3x faster** | **2.0x faster** |
| ultra_dense_quantifiers | 270.723 us | 33.945 us | 41.102 us | **8.0x faster** | **1.2x faster** |
| wildcard_match_any | 3.273 us | 184.212 ns | 36.327 us | **17.8x faster** | **197.2x faster** |
