# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.24.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, median of 3 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- Mojo matches bytes. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **24.73x**.
- **Mojo vs Rust** (76 benchmarks): faster in 63 (83%), slower in 11, equal in 2. Geometric mean **3.02x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 175.640 ns | 9.220 ns | 28.584 ns | **19.1x faster** | **3.1x faster** |
| alternation_quantifiers | 416.692 us | 34.778 us | 77.891 us | **12.0x faster** | **2.2x faster** |
| alternation_simple | 192.612 ns | 5.721 ns | 27.792 ns | **33.7x faster** | **4.9x faster** |
| anchor_start | 179.163 ns | 7.356 ns | 27.673 ns | **24.4x faster** | **3.8x faster** |
| complex_email | 15.203 us | 3.115 us | 8.968 us | **4.9x faster** | **2.9x faster** |
| complex_group_5_children | 348.323 ns | 41.865 ns | 88.955 ns | **8.3x faster** | **2.1x faster** |
| complex_number | 110.634 us | 9.674 us | 19.694 us | **11.4x faster** | **2.0x faster** |
| datetime_quantifiers | 104.803 us | 21.582 us | 63.828 us | **4.9x faster** | **3.0x faster** |
| deep_nested_groups_depth4 | 240.455 ns | 11.358 ns | 23.314 ns | **21.2x faster** | **2.1x faster** |
| dense_quantifiers | 204.486 us | 15.100 us | 20.223 us | **13.5x faster** | **1.3x faster** |
| dfa_digits_only | 1.222 ms | 117.595 us | 98.763 us | **10.4x faster** | 1.2x slower |
| dfa_dot_phone | 1.175 ms | 49.468 us | 41.766 us | **23.7x faster** | 1.2x slower |
| dfa_paren_phone | 47.210 us | 10.214 us | 12.700 us | **4.6x faster** | **1.2x faster** |
| dfa_simple_phone | 1.187 ms | 23.218 us | 143.639 us | **51.1x faster** | **6.2x faster** |
| dual_quantifiers | 102.410 us | 25.683 us | 16.809 us | **4.0x faster** | 1.5x slower |
| flexible_datetime | 124.766 us | 18.134 us | 36.378 us | **6.9x faster** | **2.0x faster** |
| flexible_phone | 1.944 ms | 65.259 us | 172.440 us | **29.8x faster** | **2.6x faster** |
| group_alternation | 295.206 ns | 5.867 ns | 27.054 ns | **50.3x faster** | **4.6x faster** |
| grouped_quantifiers | 107.337 us | 7.120 us | 12.983 us | **15.1x faster** | **1.8x faster** |
| is_match_alphanumeric | 22.816 us | 2.954 ns | 20.501 ns | **7724.7x faster** | **6.9x faster** |
| is_match_digits | 16.948 us | 3.001 ns | 40.844 ns | **5647.9x faster** | **13.6x faster** |
| is_match_lowercase | 17.354 us | 2.937 ns | 21.444 ns | **5907.8x faster** | **7.3x faster** |
| is_match_predefined_digits | 28.354 us | 2.935 ns | 20.129 ns | **9659.6x faster** | **6.9x faster** |
| is_match_predefined_word | 58.701 us | 2.952 ns | 20.267 ns | **19887.1x faster** | **6.9x faster** |
| large_8_alternations | 711.862 ns | 57.287 ns | 73.894 ns | **12.4x faster** | **1.3x faster** |
| literal_heavy_alternation | 480.320 ns | 95.677 ns | 82.341 ns | **5.0x faster** | 1.2x slower |
| literal_match_long | 6.348 us | 518.852 ns | 350.987 ns | **12.2x faster** | 1.5x slower |
| literal_match_short | 776.897 ns | 70.183 ns | 47.882 ns | **11.1x faster** | 1.5x slower |
| literal_prefix_long | 19.860 us | 1.153 us | 340.735 us | **17.2x faster** | **295.4x faster** |
| literal_prefix_short | 417.130 ns | 61.580 ns | 399.312 ns | **6.8x faster** | **6.5x faster** |
| match_all_digits | 1.623 ms | 3.370 us | 5.593 us | **481.5x faster** | **1.7x faster** |
| match_all_simple | 21.734 us | 4.416 us | 6.611 us | **4.9x faster** | **1.5x faster** |
| mixed_range_quantifiers | 94.015 us | 7.333 us | 5.947 us | **12.8x faster** | 1.2x slower |
| multi_format_phone | 4.506 ms | 78.118 us | 165.944 us | **57.7x faster** | **2.1x faster** |
| nanpa_findall | 31.430 us | 4.061 us | 11.836 us | **7.7x faster** | **2.9x faster** |
| nanpa_match_first | 246.392 ns | 17.133 ns | 37.759 ns | **14.4x faster** | **2.2x faster** |
| nanpa_search | 327.131 ns | 27.059 ns | 84.303 ns | **12.1x faster** | **3.1x faster** |
| national_phone_validation | 720.842 us | 27.695 us | 48.876 us | **26.0x faster** | **1.8x faster** |
| no_literal_baseline | 196.020 ns | 8.670 ns | 39.240 ns | **22.6x faster** | **4.5x faster** |
| optimize_extreme_quantifiers | 9.584 us | 75.959 ns | 186.698 ns | **126.2x faster** | **2.5x faster** |
| optimize_large_quantifiers | 6.934 us | 3.913 us | 751.663 ns | **1.8x faster** | 5.2x slower |
| optimize_multiple_quantifiers | 303.019 us | 22.352 us | 22.274 us | **13.6x faster** | ~equal |
| optimize_phone_quantifiers | 170.329 us | 20.093 us | 46.810 us | **8.5x faster** | **2.3x faster** |
| optimize_range_quantifier | 127.314 us | 10.031 us | 191.160 us | **12.7x faster** | **19.1x faster** |
| phone_validation | 370.591 ns | 20.490 ns | 36.362 ns | **18.1x faster** | **1.8x faster** |
| predefined_digits | 152.872 us | 310.646 ns | 15.727 us | **492.1x faster** | **50.6x faster** |
| predefined_word | 58.508 us | 21.121 us | 36.560 us | **2.8x faster** | **1.7x faster** |
| quad_quantifiers | 112.816 us | 8.850 us | 9.009 us | **12.7x faster** | ~equal |
| quantifier_one_or_more | 197.281 ns | 5.751 ns | 26.996 ns | **34.3x faster** | **4.7x faster** |
| quantifier_zero_or_more | 186.854 ns | 5.860 ns | 37.403 ns | **31.9x faster** | **6.4x faster** |
| quantifier_zero_or_one | 196.425 ns | 5.798 ns | 36.991 ns | **33.9x faster** | **6.4x faster** |
| range_alphanumeric | 23.735 us | 432.492 ns | 36.773 us | **54.9x faster** | **85.0x faster** |
| range_digits | 152.968 us | 315.952 ns | 451.464 ns | **484.2x faster** | **1.4x faster** |
| range_lowercase | 18.033 us | 199.673 ns | 36.422 us | **90.3x faster** | **182.4x faster** |
| range_quantifiers | 115.164 us | 15.136 us | 40.798 us | **7.6x faster** | **2.7x faster** |
| required_literal_short | 1.653 us | 163.818 ns | 7.195 us | **10.1x faster** | **43.9x faster** |
| simple_phone | 1.227 ms | 23.776 us | 116.255 us | **51.6x faster** | **4.9x faster** |
| single_quantifier_alpha | 138.157 us | 12.665 us | 42.863 us | **10.9x faster** | **3.4x faster** |
| single_quantifier_digits | 101.207 us | 20.209 us | 25.238 us | **5.0x faster** | **1.2x faster** |
| sparse_email_findall | 419.505 us | 857.664 ns | 1.262 us | **489.1x faster** | **1.5x faster** |
| sparse_flex_phone_findall | 484.212 us | 1.221 us | 29.696 us | **396.7x faster** | **24.3x faster** |
| sparse_phone_findall | 529.551 us | 1.667 us | 2.228 us | **317.6x faster** | **1.3x faster** |
| sparse_phone_search | 23.980 us | 2.721 us | 1.125 us | **8.8x faster** | 2.4x slower |
| sub_char_class | 1.425 ms | 138.812 us | 312.396 us | **10.3x faster** | **2.3x faster** |
| sub_digits | 1.250 ms | 108.949 us | 120.484 us | **11.5x faster** | **1.1x faster** |
| sub_group_date_fmt | 92.002 us | 14.766 us | 39.736 us | **6.2x faster** | **2.7x faster** |
| sub_group_phone_fmt | 126.712 us | 19.002 us | 58.745 us | **6.7x faster** | **3.1x faster** |
| sub_group_word_swap | 70.638 us | 39.525 us | 62.105 us | **1.8x faster** | **1.6x faster** |
| sub_limited_count | 26.742 us | 11.558 us | 7.613 us | **2.3x faster** | 1.5x slower |
| sub_literal | 5.695 us | 2.321 us | 1.696 us | **2.5x faster** | 1.4x slower |
| sub_whitespace | 107.149 us | 18.554 us | 39.147 us | **5.8x faster** | **2.1x faster** |
| toll_free_complex | 37.168 us | 7.029 us | 16.986 us | **5.3x faster** | **2.4x faster** |
| toll_free_simple | 69.045 us | 8.462 us | 29.028 us | **8.2x faster** | **3.4x faster** |
| triple_quantifiers | 98.704 us | 7.370 us | 12.306 us | **13.4x faster** | **1.7x faster** |
| ultra_dense_quantifiers | 281.458 us | 35.398 us | 41.319 us | **8.0x faster** | **1.2x faster** |
| wildcard_match_any | 3.401 us | 187.808 ns | 36.492 us | **18.1x faster** | **194.3x faster** |
