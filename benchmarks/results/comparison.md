# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.26.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, best of 5 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- In Mojo `\d` and `\w` are ASCII. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **26.07x**.
- **Mojo vs Rust** (76 benchmarks): faster in 66 (87%), slower in 5, equal in 5. Geometric mean **3.16x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 168.709 ns | 10.060 ns | 27.524 ns | **16.8x faster** | **2.7x faster** |
| alternation_quantifiers | 385.220 us | 26.859 us | 67.675 us | **14.3x faster** | **2.5x faster** |
| alternation_simple | 170.546 ns | 5.041 ns | 25.948 ns | **33.8x faster** | **5.1x faster** |
| anchor_start | 163.806 ns | 7.576 ns | 26.499 ns | **21.6x faster** | **3.5x faster** |
| complex_email | 14.575 us | 2.878 us | 5.724 us | **5.1x faster** | **2.0x faster** |
| complex_group_5_children | 317.496 ns | 36.044 ns | 79.832 ns | **8.8x faster** | **2.2x faster** |
| complex_number | 98.423 us | 6.601 us | 18.558 us | **14.9x faster** | **2.8x faster** |
| datetime_quantifiers | 92.926 us | 20.484 us | 60.756 us | **4.5x faster** | **3.0x faster** |
| deep_nested_groups_depth4 | 218.460 ns | 12.302 ns | 20.583 ns | **17.8x faster** | **1.7x faster** |
| dense_quantifiers | 180.380 us | 11.729 us | 18.432 us | **15.4x faster** | **1.6x faster** |
| dfa_digits_only | 1.080 ms | 27.801 us | 89.947 us | **38.8x faster** | **3.2x faster** |
| dfa_dot_phone | 1.081 ms | 34.782 us | 38.392 us | **31.1x faster** | **1.1x faster** |
| dfa_paren_phone | 45.120 us | 9.038 us | 11.829 us | **5.0x faster** | **1.3x faster** |
| dfa_simple_phone | 1.076 ms | 20.076 us | 82.854 us | **53.6x faster** | **4.1x faster** |
| dual_quantifiers | 94.257 us | 22.700 us | 16.157 us | **4.2x faster** | 1.4x slower |
| flexible_datetime | 111.925 us | 17.675 us | 33.221 us | **6.3x faster** | **1.9x faster** |
| flexible_phone | 1.758 ms | 55.207 us | 161.589 us | **31.9x faster** | **2.9x faster** |
| group_alternation | 159.355 ns | 5.082 ns | 25.961 ns | **31.4x faster** | **5.1x faster** |
| grouped_quantifiers | 100.998 us | 5.783 us | 11.940 us | **17.5x faster** | **2.1x faster** |
| is_match_alphanumeric | 20.668 us | 2.552 ns | 18.216 ns | **8099.9x faster** | **7.1x faster** |
| is_match_digits | 15.520 us | 2.519 ns | 18.119 ns | **6161.3x faster** | **7.2x faster** |
| is_match_lowercase | 15.436 us | 2.541 ns | 18.124 ns | **6075.3x faster** | **7.1x faster** |
| is_match_predefined_digits | 25.829 us | 2.517 ns | 18.283 ns | **10259.9x faster** | **7.3x faster** |
| is_match_predefined_word | 51.087 us | 2.527 ns | 18.185 ns | **20214.4x faster** | **7.2x faster** |
| large_8_alternations | 376.101 ns | 52.931 ns | 70.456 ns | **7.1x faster** | **1.3x faster** |
| literal_heavy_alternation | 438.498 ns | 77.818 ns | 76.807 ns | **5.6x faster** | ~equal |
| literal_match_long | 5.837 us | 423.622 ns | 336.324 ns | **13.8x faster** | 1.3x slower |
| literal_match_short | 708.195 ns | 55.275 ns | 45.790 ns | **12.8x faster** | 1.2x slower |
| literal_prefix_long | 19.340 us | 1.272 us | 329.160 us | **15.2x faster** | **258.7x faster** |
| literal_prefix_short | 229.215 ns | 56.377 ns | 386.083 ns | **4.1x faster** | **6.8x faster** |
| match_all_digits | 1.224 ms | 3.017 us | 5.449 us | **405.8x faster** | **1.8x faster** |
| match_all_simple | 19.493 us | 4.236 us | 6.264 us | **4.6x faster** | **1.5x faster** |
| mixed_range_quantifiers | 88.395 us | 4.972 us | 5.176 us | **17.8x faster** | ~equal |
| multi_format_phone | 4.130 ms | 64.961 us | 160.985 us | **63.6x faster** | **2.5x faster** |
| nanpa_findall | 29.288 us | 3.840 us | 11.015 us | **7.6x faster** | **2.9x faster** |
| nanpa_match_first | 224.038 ns | 15.795 ns | 32.751 ns | **14.2x faster** | **2.1x faster** |
| nanpa_search | 294.731 ns | 24.914 ns | 58.042 ns | **11.8x faster** | **2.3x faster** |
| national_phone_validation | 678.854 us | 26.443 us | 44.372 us | **25.7x faster** | **1.7x faster** |
| no_literal_baseline | 184.965 ns | 8.986 ns | 37.977 ns | **20.6x faster** | **4.2x faster** |
| optimize_extreme_quantifiers | 8.705 us | 65.746 ns | 163.386 ns | **132.4x faster** | **2.5x faster** |
| optimize_large_quantifiers | 6.276 us | 708.616 ns | 723.504 ns | **8.9x faster** | ~equal |
| optimize_multiple_quantifiers | 279.532 us | 14.636 us | 19.256 us | **19.1x faster** | **1.3x faster** |
| optimize_phone_quantifiers | 153.175 us | 17.890 us | 41.194 us | **8.6x faster** | **2.3x faster** |
| optimize_range_quantifier | 116.069 us | 10.096 us | 37.312 us | **11.5x faster** | **3.7x faster** |
| phone_validation | 342.720 ns | 19.530 ns | 34.876 ns | **17.5x faster** | **1.8x faster** |
| predefined_digits | 131.189 us | 262.728 ns | 15.188 us | **499.3x faster** | **57.8x faster** |
| predefined_word | 51.389 us | 20.326 us | 35.276 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 98.570 us | 7.527 us | 8.714 us | **13.1x faster** | **1.2x faster** |
| quantifier_one_or_more | 170.360 ns | 7.139 ns | 25.963 ns | **23.9x faster** | **3.6x faster** |
| quantifier_zero_or_more | 161.887 ns | 5.087 ns | 35.752 ns | **31.8x faster** | **7.0x faster** |
| quantifier_zero_or_one | 170.666 ns | 5.085 ns | 35.942 ns | **33.6x faster** | **7.1x faster** |
| range_alphanumeric | 20.523 us | 412.511 ns | 35.256 us | **49.8x faster** | **85.5x faster** |
| range_digits | 124.257 us | 262.641 ns | 433.191 ns | **473.1x faster** | **1.6x faster** |
| range_lowercase | 15.533 us | 191.903 ns | 35.216 us | **80.9x faster** | **183.5x faster** |
| range_quantifiers | 104.272 us | 12.166 us | 37.218 us | **8.6x faster** | **3.1x faster** |
| required_literal_short | 1.589 us | 145.524 ns | 6.958 us | **10.9x faster** | **47.8x faster** |
| simple_phone | 1.037 ms | 20.167 us | 112.832 us | **51.4x faster** | **5.6x faster** |
| single_quantifier_alpha | 123.460 us | 11.684 us | 36.890 us | **10.6x faster** | **3.2x faster** |
| single_quantifier_digits | 90.655 us | 19.487 us | 23.239 us | **4.7x faster** | **1.2x faster** |
| sparse_email_findall | 383.047 us | 868.608 ns | 1.149 us | **441.0x faster** | **1.3x faster** |
| sparse_flex_phone_findall | 438.114 us | 1.171 us | 28.464 us | **374.1x faster** | **24.3x faster** |
| sparse_phone_findall | 471.874 us | 1.588 us | 1.930 us | **297.2x faster** | **1.2x faster** |
| sparse_phone_search | 23.087 us | 1.010 us | 991.732 ns | **22.9x faster** | ~equal |
| sub_char_class | 1.243 ms | 119.480 us | 273.631 us | **10.4x faster** | **2.3x faster** |
| sub_digits | 1.060 ms | 96.550 us | 115.376 us | **11.0x faster** | **1.2x faster** |
| sub_group_date_fmt | 86.435 us | 11.600 us | 36.389 us | **7.5x faster** | **3.1x faster** |
| sub_group_phone_fmt | 118.616 us | 14.765 us | 54.161 us | **8.0x faster** | **3.7x faster** |
| sub_group_word_swap | 65.638 us | 37.098 us | 36.194 us | **1.8x faster** | ~equal |
| sub_limited_count | 25.316 us | 9.223 us | 6.824 us | **2.7x faster** | 1.4x slower |
| sub_literal | 5.444 us | 2.028 us | 1.416 us | **2.7x faster** | 1.4x slower |
| sub_whitespace | 92.878 us | 14.805 us | 35.614 us | **6.3x faster** | **2.4x faster** |
| toll_free_complex | 35.799 us | 6.499 us | 15.448 us | **5.5x faster** | **2.4x faster** |
| toll_free_simple | 63.657 us | 6.851 us | 26.800 us | **9.3x faster** | **3.9x faster** |
| triple_quantifiers | 89.245 us | 5.824 us | 11.738 us | **15.3x faster** | **2.0x faster** |
| ultra_dense_quantifiers | 262.612 us | 34.138 us | 39.729 us | **7.7x faster** | **1.2x faster** |
| wildcard_match_any | 3.238 us | 179.815 ns | 35.256 us | **18.0x faster** | **196.1x faster** |
