# New York's transmission interfaces

`interfaces.csv` lists the interfaces of ACORN's network inside New York. `write_acorn_ratings` uses it to find out how
much of each limit is left in hot weather.

| Column | Meaning |
|:---|:---|
| `interface` | the interface's name in ACORN |
| `name` | its name in the documents of the New York Independent System Operator (NYISO), or the places it joins |
| `crosses` | `overhead` or `cable`, for the lines that limit it |
| `thermal_mw` | its thermal limit in summer, in MW: the most power that can cross it before a line overheats |
| `conductor_c` | the conductor temperature that this limit assumes, in °C |
| `limiting_line` | the line that sets the thermal limit, as NYISO names it |

## Thermal limits

They are the emergency thermal limits for the summer peak of 2030 in Figure 11 of NYISO's [2025 Comprehensive Area
Transmission Review](https://www.nysrc.org/wp-content/uploads/2026/03/B.2-R1-2025_NYISO-CompATR-Study-Year-2030-DRAFT03052026.pdf)
(draft of 5 March 2026).

- The review gives no air temperature. We assume 35 °C, as for the summer ratings of New York's transmission owners.
- `conductor_c` is 95 if the review gives the line's normal rating, and 125 if it gives the short-term emergency rating.
  These are the temperatures for steel-core conductors in the owners' [2020
  report](https://www.nyiso.com/documents/20142/1402024/NYTO-2019-Tie-Line-Report-V01-2020-January-9.pdf/7029e9e9-3f76-5355-5646-8b1f18699750).
- The review has no limits for Marcy South, Capital-Hudson Valley, Millwood South, and Central East with Marcy South.
- West Central has none here. The review gives 1,175 MW, far below the 1,800 MW for summer in NYISO's [2026 Reliability
  Needs Assessment](https://www.nyiso.com/documents/20142/59749217/2026-RNA-Appendices-Final.pdf/ba8f75b7-0fea-53ee-6308-27db5a1edad0).

## Cables

The interfaces into New York City and Long Island are marked `cable`, so they don't change with the air temperature, and
the table leaves out the review's limits for them. NYISO's [winter 2025-26 operating
study](https://www.nyiso.com/documents/20142/3691300/Winter2025-26-Operating-Study-Report-APPROVED.pdf/2bd22be2-bd80-647a-c530-7943756cfe76)
rates the line that limits Dunwoodie South, Dunwoodie-Mott Haven, as a cable.
