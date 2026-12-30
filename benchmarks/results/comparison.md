# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.28.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, best of 5 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- `\w` knows about all letters in the three. `\d` is ASCII in Mojo, but not in `re` and `regex`, which run with their defaults. With ASCII classes Rust is faster at both.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **26.15x**.
- **Mojo vs Rust** (76 benchmarks): faster in 68 (89%), slower in 7, equal in 1. Geometric mean **3.14x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 168.667 ns | 8.757 ns | 27.552 ns | **19.3x faster** | **3.1x faster** |
| alternation_quantifiers | 386.586 us | 28.274 us | 67.752 us | **13.7x faster** | **2.4x faster** |
| alternation_simple | 171.824 ns | 4.719 ns | 25.967 ns | **36.4x faster** | **5.5x faster** |
| anchor_start | 165.666 ns | 7.087 ns | 26.745 ns | **23.4x faster** | **3.8x faster** |
| complex_email | 14.730 us | 2.945 us | 5.746 us | **5.0x faster** | **2.0x faster** |
| complex_group_5_children | 319.195 ns | 39.928 ns | 79.841 ns | **8.0x faster** | **2.0x faster** |
| complex_number | 99.538 us | 6.519 us | 18.609 us | **15.3x faster** | **2.9x faster** |
| datetime_quantifiers | 93.967 us | 20.482 us | 60.094 us | **4.6x faster** | **2.9x faster** |
| deep_nested_groups_depth4 | 222.581 ns | 12.027 ns | 21.058 ns | **18.5x faster** | **1.8x faster** |
| dense_quantifiers | 185.261 us | 12.115 us | 18.414 us | **15.3x faster** | **1.5x faster** |
| dfa_digits_only | 1.088 ms | 25.375 us | 90.210 us | **42.9x faster** | **3.6x faster** |
| dfa_dot_phone | 1.084 ms | 34.761 us | 38.447 us | **31.2x faster** | **1.1x faster** |
| dfa_paren_phone | 45.754 us | 8.941 us | 11.842 us | **5.1x faster** | **1.3x faster** |
| dfa_simple_phone | 1.078 ms | 20.328 us | 83.247 us | **53.0x faster** | **4.1x faster** |
| dual_quantifiers | 94.805 us | 24.087 us | 16.078 us | **3.9x faster** | 1.5x slower |
| flexible_datetime | 112.501 us | 17.570 us | 33.187 us | **6.4x faster** | **1.9x faster** |
| flexible_phone | 1.762 ms | 57.757 us | 161.673 us | **30.5x faster** | **2.8x faster** |
| group_alternation | 160.380 ns | 4.747 ns | 25.971 ns | **33.8x faster** | **5.5x faster** |
| grouped_quantifiers | 99.681 us | 5.839 us | 11.750 us | **17.1x faster** | **2.0x faster** |
| is_match_alphanumeric | 20.954 us | 2.310 ns | 18.127 ns | **9073.0x faster** | **7.8x faster** |
| is_match_digits | 15.544 us | 2.319 ns | 18.363 ns | **6704.0x faster** | **7.9x faster** |
| is_match_lowercase | 15.602 us | 2.319 ns | 18.197 ns | **6727.9x faster** | **7.8x faster** |
| is_match_predefined_digits | 26.050 us | 2.296 ns | 18.066 ns | **11343.9x faster** | **7.9x faster** |
| is_match_predefined_word | 51.691 us | 3.075 ns | 18.439 ns | **16810.1x faster** | **6.0x faster** |
| large_8_alternations | 389.558 ns | 54.663 ns | 71.053 ns | **7.1x faster** | **1.3x faster** |
| literal_heavy_alternation | 447.273 ns | 88.880 ns | 77.116 ns | **5.0x faster** | 1.2x slower |
| literal_match_long | 5.861 us | 392.504 ns | 335.750 ns | **14.9x faster** | 1.2x slower |
| literal_match_short | 713.013 ns | 51.279 ns | 46.011 ns | **13.9x faster** | 1.1x slower |
| literal_prefix_long | 19.371 us | 1.276 us | 329.473 us | **15.2x faster** | **258.2x faster** |
| literal_prefix_short | 234.070 ns | 57.178 ns | 385.664 ns | **4.1x faster** | **6.7x faster** |
| match_all_digits | 1.215 ms | 3.072 us | 5.349 us | **395.6x faster** | **1.7x faster** |
| match_all_simple | 19.979 us | 3.824 us | 6.163 us | **5.2x faster** | **1.6x faster** |
| mixed_range_quantifiers | 88.629 us | 4.805 us | 5.181 us | **18.4x faster** | **1.1x faster** |
| multi_format_phone | 4.196 ms | 68.234 us | 158.617 us | **61.5x faster** | **2.3x faster** |
| nanpa_findall | 29.503 us | 3.908 us | 10.897 us | **7.5x faster** | **2.8x faster** |
| nanpa_match_first | 223.614 ns | 15.789 ns | 32.687 ns | **14.2x faster** | **2.1x faster** |
| nanpa_search | 293.602 ns | 27.787 ns | 58.888 ns | **10.6x faster** | **2.1x faster** |
| national_phone_validation | 688.304 us | 29.009 us | 45.811 us | **23.7x faster** | **1.6x faster** |
| no_literal_baseline | 187.847 ns | 9.524 ns | 38.451 ns | **19.7x faster** | **4.0x faster** |
| optimize_extreme_quantifiers | 8.764 us | 67.320 ns | 163.822 ns | **130.2x faster** | **2.4x faster** |
| optimize_large_quantifiers | 6.439 us | 649.701 ns | 723.972 ns | **9.9x faster** | **1.1x faster** |
| optimize_multiple_quantifiers | 285.841 us | 15.451 us | 19.271 us | **18.5x faster** | **1.2x faster** |
| optimize_phone_quantifiers | 153.172 us | 17.854 us | 40.698 us | **8.6x faster** | **2.3x faster** |
| optimize_range_quantifier | 118.076 us | 10.634 us | 37.516 us | **11.1x faster** | **3.5x faster** |
| phone_validation | 344.859 ns | 20.338 ns | 35.737 ns | **17.0x faster** | **1.8x faster** |
| predefined_digits | 133.200 us | 253.680 ns | 15.195 us | **525.1x faster** | **59.9x faster** |
| predefined_word | 51.561 us | 20.576 us | 35.258 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 99.290 us | 7.577 us | 8.716 us | **13.1x faster** | **1.2x faster** |
| quantifier_one_or_more | 171.656 ns | 7.069 ns | 26.256 ns | **24.3x faster** | **3.7x faster** |
| quantifier_zero_or_more | 162.821 ns | 4.679 ns | 36.056 ns | **34.8x faster** | **7.7x faster** |
| quantifier_zero_or_one | 175.761 ns | 4.734 ns | 35.778 ns | **37.1x faster** | **7.6x faster** |
| range_alphanumeric | 20.716 us | 414.552 ns | 35.252 us | **50.0x faster** | **85.0x faster** |
| range_digits | 124.820 us | 253.313 ns | 434.659 ns | **492.8x faster** | **1.7x faster** |
| range_lowercase | 15.709 us | 195.146 ns | 35.269 us | **80.5x faster** | **180.7x faster** |
| range_quantifiers | 106.294 us | 12.028 us | 36.898 us | **8.8x faster** | **3.1x faster** |
| required_literal_short | 1.582 us | 145.731 ns | 6.986 us | **10.9x faster** | **47.9x faster** |
| simple_phone | 1.045 ms | 20.389 us | 115.116 us | **51.3x faster** | **5.6x faster** |
| single_quantifier_alpha | 126.768 us | 11.819 us | 36.531 us | **10.7x faster** | **3.1x faster** |
| single_quantifier_digits | 91.055 us | 20.377 us | 23.140 us | **4.5x faster** | **1.1x faster** |
| sparse_email_findall | 392.197 us | 863.030 ns | 1.152 us | **454.4x faster** | **1.3x faster** |
| sparse_flex_phone_findall | 452.760 us | 1.120 us | 29.140 us | **404.1x faster** | **26.0x faster** |
| sparse_phone_findall | 478.930 us | 1.588 us | 1.918 us | **301.7x faster** | **1.2x faster** |
| sparse_phone_search | 23.084 us | 987.820 ns | 972.036 ns | **23.4x faster** | ~equal |
| sub_char_class | 1.256 ms | 125.470 us | 274.451 us | **10.0x faster** | **2.2x faster** |
| sub_digits | 1.068 ms | 95.580 us | 115.352 us | **11.2x faster** | **1.2x faster** |
| sub_group_date_fmt | 88.445 us | 12.694 us | 36.662 us | **7.0x faster** | **2.9x faster** |
| sub_group_phone_fmt | 118.073 us | 16.280 us | 53.422 us | **7.3x faster** | **3.3x faster** |
| sub_group_word_swap | 67.247 us | 39.574 us | 36.336 us | **1.7x faster** | 1.1x slower |
| sub_limited_count | 25.739 us | 10.160 us | 6.793 us | **2.5x faster** | 1.5x slower |
| sub_literal | 5.462 us | 2.180 us | 1.410 us | **2.5x faster** | 1.5x slower |
| sub_whitespace | 93.658 us | 16.715 us | 35.766 us | **5.6x faster** | **2.1x faster** |
| toll_free_complex | 35.772 us | 6.838 us | 15.513 us | **5.2x faster** | **2.3x faster** |
| toll_free_simple | 64.412 us | 6.982 us | 26.494 us | **9.2x faster** | **3.8x faster** |
| triple_quantifiers | 88.048 us | 5.849 us | 11.754 us | **15.1x faster** | **2.0x faster** |
| ultra_dense_quantifiers | 280.223 us | 36.740 us | 39.628 us | **7.6x faster** | **1.1x faster** |
| wildcard_match_any | 3.158 us | 181.072 ns | 35.359 us | **17.4x faster** | **195.3x faster** |
