# Benchmark Results

Written by `benchmarks/compare_all.py`.

- **Mojo**: mojo-regex 0.27.0, Mojo 1.3.0
- **Python**: CPython 3.14.8, `re` module
- **Rust**: `regex` 1.11.1, `--release` with `-C target-cpu=native`
- **Methodology**: compiled regex, 500ms per benchmark, best of 5 alternating rounds. The three run the same operation, pattern and text, and get the same number of matches.
- In Mojo `\d` and `\w` are ASCII. `re` and `regex` run with their defaults, which support Unicode. With ASCII classes Rust is faster at `\d` and `\w`.

## Aggregate

- **Mojo vs Python** (76 benchmarks): faster in 76 (100%), slower in 0, equal in 0. Geometric mean **25.56x**.
- **Mojo vs Rust** (76 benchmarks): faster in 67 (88%), slower in 5, equal in 4. Geometric mean **3.10x**.

## Full comparison

| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |
|---|---|---|---|---|---|
| alternation_common_prefix | 168.385 ns | 10.046 ns | 27.510 ns | **16.8x faster** | **2.7x faster** |
| alternation_quantifiers | 379.972 us | 29.092 us | 68.052 us | **13.1x faster** | **2.3x faster** |
| alternation_simple | 169.756 ns | 5.131 ns | 25.967 ns | **33.1x faster** | **5.1x faster** |
| anchor_start | 165.522 ns | 7.733 ns | 26.499 ns | **21.4x faster** | **3.4x faster** |
| complex_email | 14.516 us | 2.904 us | 5.742 us | **5.0x faster** | **2.0x faster** |
| complex_group_5_children | 319.329 ns | 36.648 ns | 81.683 ns | **8.7x faster** | **2.2x faster** |
| complex_number | 99.272 us | 6.937 us | 18.622 us | **14.3x faster** | **2.7x faster** |
| datetime_quantifiers | 91.965 us | 20.606 us | 59.228 us | **4.5x faster** | **2.9x faster** |
| deep_nested_groups_depth4 | 221.067 ns | 12.181 ns | 20.584 ns | **18.1x faster** | **1.7x faster** |
| dense_quantifiers | 180.715 us | 12.065 us | 18.361 us | **15.0x faster** | **1.5x faster** |
| dfa_digits_only | 1.072 ms | 27.825 us | 90.118 us | **38.5x faster** | **3.2x faster** |
| dfa_dot_phone | 1.077 ms | 35.172 us | 38.239 us | **30.6x faster** | **1.1x faster** |
| dfa_paren_phone | 45.549 us | 8.906 us | 11.986 us | **5.1x faster** | **1.3x faster** |
| dfa_simple_phone | 1.074 ms | 20.158 us | 83.407 us | **53.3x faster** | **4.1x faster** |
| dual_quantifiers | 93.735 us | 21.653 us | 16.181 us | **4.3x faster** | 1.3x slower |
| flexible_datetime | 110.993 us | 17.778 us | 33.255 us | **6.2x faster** | **1.9x faster** |
| flexible_phone | 1.758 ms | 62.227 us | 161.509 us | **28.3x faster** | **2.6x faster** |
| group_alternation | 160.748 ns | 5.079 ns | 25.970 ns | **31.6x faster** | **5.1x faster** |
| grouped_quantifiers | 99.033 us | 5.838 us | 11.744 us | **17.0x faster** | **2.0x faster** |
| is_match_alphanumeric | 20.499 us | 3.038 ns | 18.063 ns | **6747.9x faster** | **5.9x faster** |
| is_match_digits | 15.452 us | 3.039 ns | 18.182 ns | **5083.8x faster** | **6.0x faster** |
| is_match_lowercase | 15.446 us | 3.038 ns | 18.056 ns | **5083.7x faster** | **5.9x faster** |
| is_match_predefined_digits | 25.689 us | 3.045 ns | 18.136 ns | **8436.6x faster** | **6.0x faster** |
| is_match_predefined_word | 51.271 us | 3.031 ns | 18.131 ns | **16913.9x faster** | **6.0x faster** |
| large_8_alternations | 380.657 ns | 56.187 ns | 70.510 ns | **6.8x faster** | **1.3x faster** |
| literal_heavy_alternation | 440.090 ns | 77.190 ns | 76.751 ns | **5.7x faster** | ~equal |
| literal_match_long | 5.850 us | 387.149 ns | 335.604 ns | **15.1x faster** | 1.2x slower |
| literal_match_short | 714.311 ns | 50.990 ns | 46.858 ns | **14.0x faster** | 1.1x slower |
| literal_prefix_long | 18.747 us | 1.286 us | 329.000 us | **14.6x faster** | **255.9x faster** |
| literal_prefix_short | 230.112 ns | 55.342 ns | 385.875 ns | **4.2x faster** | **7.0x faster** |
| match_all_digits | 1.216 ms | 3.047 us | 5.390 us | **399.2x faster** | **1.8x faster** |
| match_all_simple | 19.573 us | 3.672 us | 6.143 us | **5.3x faster** | **1.7x faster** |
| mixed_range_quantifiers | 87.689 us | 5.004 us | 5.176 us | **17.5x faster** | ~equal |
| multi_format_phone | 4.149 ms | 73.817 us | 157.961 us | **56.2x faster** | **2.1x faster** |
| nanpa_findall | 28.592 us | 3.906 us | 11.470 us | **7.3x faster** | **2.9x faster** |
| nanpa_match_first | 225.297 ns | 15.781 ns | 32.726 ns | **14.3x faster** | **2.1x faster** |
| nanpa_search | 294.651 ns | 25.103 ns | 57.672 ns | **11.7x faster** | **2.3x faster** |
| national_phone_validation | 686.420 us | 26.245 us | 44.253 us | **26.2x faster** | **1.7x faster** |
| no_literal_baseline | 187.558 ns | 8.986 ns | 37.770 ns | **20.9x faster** | **4.2x faster** |
| optimize_extreme_quantifiers | 8.691 us | 70.223 ns | 165.233 ns | **123.8x faster** | **2.4x faster** |
| optimize_large_quantifiers | 6.265 us | 663.803 ns | 725.096 ns | **9.4x faster** | **1.1x faster** |
| optimize_multiple_quantifiers | 284.013 us | 15.467 us | 19.252 us | **18.4x faster** | **1.2x faster** |
| optimize_phone_quantifiers | 150.932 us | 17.987 us | 41.445 us | **8.4x faster** | **2.3x faster** |
| optimize_range_quantifier | 115.693 us | 8.483 us | 37.323 us | **13.6x faster** | **4.4x faster** |
| phone_validation | 343.431 ns | 19.645 ns | 35.748 ns | **17.5x faster** | **1.8x faster** |
| predefined_digits | 132.611 us | 251.620 ns | 15.191 us | **527.0x faster** | **60.4x faster** |
| predefined_word | 51.492 us | 20.376 us | 35.256 us | **2.5x faster** | **1.7x faster** |
| quad_quantifiers | 98.616 us | 7.533 us | 8.707 us | **13.1x faster** | **1.2x faster** |
| quantifier_one_or_more | 177.169 ns | 7.204 ns | 25.960 ns | **24.6x faster** | **3.6x faster** |
| quantifier_zero_or_more | 162.221 ns | 5.152 ns | 35.765 ns | **31.5x faster** | **6.9x faster** |
| quantifier_zero_or_one | 174.762 ns | 5.132 ns | 35.812 ns | **34.1x faster** | **7.0x faster** |
| range_alphanumeric | 20.858 us | 413.750 ns | 35.297 us | **50.4x faster** | **85.3x faster** |
| range_digits | 125.260 us | 252.758 ns | 434.127 ns | **495.6x faster** | **1.7x faster** |
| range_lowercase | 15.759 us | 191.390 ns | 35.218 us | **82.3x faster** | **184.0x faster** |
| range_quantifiers | 104.428 us | 12.070 us | 37.105 us | **8.7x faster** | **3.1x faster** |
| required_literal_short | 1.590 us | 145.645 ns | 6.959 us | **10.9x faster** | **47.8x faster** |
| simple_phone | 1.060 ms | 20.531 us | 112.443 us | **51.6x faster** | **5.5x faster** |
| single_quantifier_alpha | 122.502 us | 10.169 us | 36.612 us | **12.0x faster** | **3.6x faster** |
| single_quantifier_digits | 89.797 us | 18.897 us | 23.318 us | **4.8x faster** | **1.2x faster** |
| sparse_email_findall | 385.282 us | 863.481 ns | 1.168 us | **446.2x faster** | **1.4x faster** |
| sparse_flex_phone_findall | 446.150 us | 1.274 us | 28.471 us | **350.2x faster** | **22.3x faster** |
| sparse_phone_findall | 473.722 us | 1.611 us | 1.933 us | **294.0x faster** | **1.2x faster** |
| sparse_phone_search | 23.059 us | 1.000 us | 987.069 ns | **23.1x faster** | ~equal |
| sub_char_class | 1.241 ms | 117.772 us | 272.304 us | **10.5x faster** | **2.3x faster** |
| sub_digits | 1.069 ms | 108.692 us | 114.969 us | **9.8x faster** | **1.1x faster** |
| sub_group_date_fmt | 86.239 us | 11.562 us | 36.716 us | **7.5x faster** | **3.2x faster** |
| sub_group_phone_fmt | 117.817 us | 14.814 us | 53.589 us | **8.0x faster** | **3.6x faster** |
| sub_group_word_swap | 65.812 us | 35.921 us | 36.115 us | **1.8x faster** | ~equal |
| sub_limited_count | 25.313 us | 12.149 us | 6.801 us | **2.1x faster** | 1.8x slower |
| sub_literal | 5.471 us | 2.596 us | 1.424 us | **2.1x faster** | 1.8x slower |
| sub_whitespace | 92.445 us | 15.275 us | 35.685 us | **6.1x faster** | **2.3x faster** |
| toll_free_complex | 35.614 us | 6.605 us | 15.639 us | **5.4x faster** | **2.4x faster** |
| toll_free_simple | 64.390 us | 7.170 us | 26.798 us | **9.0x faster** | **3.7x faster** |
| triple_quantifiers | 89.087 us | 5.853 us | 11.760 us | **15.2x faster** | **2.0x faster** |
| ultra_dense_quantifiers | 261.078 us | 35.087 us | 39.847 us | **7.4x faster** | **1.1x faster** |
| wildcard_match_any | 3.243 us | 179.788 ns | 35.271 us | **18.0x faster** | **196.2x faster** |
