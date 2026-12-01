# Missing comments and text-derived estimates

A simulation study of what happens to summaries of open-ended comments when respondents skip the comment box, and whether the ratings that every respondent gave can correct them.

## Motivation

Course evaluations, organizational surveys, and customer feedback forms usually pair rating questions with an optional comment box, and many respondents leave the box blank. If the decision to write a comment is related to how respondents perceive their experience or to what they want to say, summaries of the written comments, such as "overall sentiment is positive," can be biased.

This project treats a skipped comment as missing data. I derive three outcomes from the comments: (1) mean tone, (2) the share of comments that mention the course workload, and (3) how tone changes with the difficulty rating. I then use the ratings that every respondent gave to correct for the missing comments, while the simulation controls how many comments are missing and why. The design combines natural language processing, which turns each comment into numbers, with a missing-data framework, so that I can evaluate how much bias different amounts and kinds of missing comments introduce and how far the ratings can recover the three outcomes.

## Data

The project uses a public sample of the RateMyProfessor data set (He, 2020): 20,000 student posts, each with a 1–5 quality rating, a 1–5 difficulty rating, and a comment. I excluded posts missing either rating and the 970 posts without a comment, which left an analytic sample of 19,025 commented posts from 1,415 professors. Posts are clustered within professors (up to 20 per professor), and 39% of the variance in quality ratings lies between professors.

## Measuring the comments

| Measure | Method | Population value |
| --- | --- | --- |
| Tone | P(positive) − P(negative) from a three-class sentiment model (Loureiro et al., 2022), from −1 to 1 | Mean 0.30 |
| Workload | 1 if the comment talks about the amount of work or time the course demands, heavy or light, from two keyword lists | 25.9% of comments |

Tone tracks the quality rating closely (r = .83). Mentioning workload is unrelated to the quality rating (r = −.01) and to the difficulty rating (r = −.01).

**Checking the workload measure.** Comments were coded by hand as discussing workload or not (exams or grading alone, lecture style, and general difficulty do not count). A first sample of 120 comments was used to write the keyword lists, so its accuracy is optimistic. A second, independent sample of 80 comments was coded without seeing the keyword flags. Both samples are stratified by flag, so precision and recall are weighted to the full set of comments.

| Sample | Precision | Recall | Hand-coded share discussing workload |
| --- | --- | --- | --- |
| Development (120, used to write the lists) | .76 | .91 | 27% |
| Holdout (80, independent) | **.75** | **.60** | 32% |

Three in four flagged comments discuss workload, and the measure catches about 60% of comments that do. It misses effort described indirectly ("you have to put in the time," "a lot of memorization"). The results below concern comments the measure flags.

## Design

**Sampling.** Each replication draws 150 professors (about 2,000 posts) and keeps all of their commented posts.

**Missing comments.** A comment is deleted with probability given by a logistic model, calibrated so that 30%, 50%, or 80% of comments are missing. Every mechanism includes a professor-level random effect (SD 0.5 on the log-odds scale), because students of some instructors comment more than others. The driving variable shifts the log-odds of a missing comment by 1 per SD.

| Mechanism | Who skips the comment | Type |
| --- | --- | --- |
| At random | No one in particular | Missing completely at random |
| Satisfied students skip | Students who gave higher quality ratings | Missing at random given the ratings |
| Positive comments go unwritten | Students whose comment would have been positive | Missing not at random (depends on tone) |
| Workload complaints get written | Students without something to say about workload | Missing not at random (depends on content) |

**What is estimated.** Three summaries of all comments in the population: mean tone (0.30), the share of comments mentioning workload (26%), and the slope of tone on the difficulty rating (−0.25).

**Methods.** All corrections use the quality rating, the difficulty rating, and the year of the post.

| Method | Point estimate | Naive interval | Cluster-aware interval |
| --- | --- | --- | --- |
| Commenters only | Comments that were written | — | Cluster-robust standard errors |
| Weighting (IPW) | Weighting by the inverse of the estimated probability of commenting | Treats the probabilities as known and posts as independent | Cluster bootstrap (200 resamples of professors) that refits every model |
| Doubly robust (AIPW) | Augmented IPW with outcome regressions (Robins, Rotnitzky, & Zhao, 1994) | Influence-function standard errors | Same cluster bootstrap |
| Multiple imputation (MI) | `mice` with predictive mean matching for tone and logistic regression for workload (m = 20) | Single-level imputation, model-based standard errors | Professor-level mean ratings added to the imputation model; cluster-robust variances pooled with Rubin's rules |

**Evaluation.** 500 replications per condition. For each method: bias (the average estimate minus the population value), root mean squared error, coverage (the share of 95% intervals that contain the population value, which should be about .95), and interval width. Monte Carlo standard errors are about 0.01 for coverage and about 0.002 for the bias of mean tone.

## Results

**Mean tone at a glance.** The mean tone of all comments is 0.30 on a scale from −1 to 1. Each cell shows the average estimate from the written comments alone → after correction (the average of weighting, the doubly robust estimator, and imputation, which agree within 0.02).

| Why comments are missing | 30% missing | 50% missing | 80% missing |
| --- | --- | --- | --- |
| At random | 0.30 → 0.30 | 0.30 → 0.30 | 0.30 → 0.30 |
| Satisfied students skip | 0.16 → 0.30 | 0.03 → 0.30 | −0.22 → 0.30 |
| Positive comments go unwritten | 0.12 → 0.25 | −0.03 → 0.20 | −0.30 → 0.09 |
| Workload complaints get written | 0.30 → 0.30 | 0.30 → 0.30 | 0.29 → 0.29 |

![Bias by mechanism, missing rate, and method](figures/bias.png)

1. **When a rating explains who skips, the corrections remove the bias.** If satisfied students skip the comment box, the comments that remain look far less positive than students' views overall: mean tone falls from 0.30 to 0.03 when half the comments are missing and to −0.22 when 80% are. Weighting, the doubly robust estimator, and imputation all return estimates within 0.004 of 0.30.

2. **When skipping depends on what the comment would say, the corrections help only as far as a rating tracks it.**
   - *Positive comments go unwritten.* With half the comments missing, the remaining ones look neutral (−0.03); with 80% missing, they look negative (−0.30), although 59% of all comments are clearly positive. The corrections recover about two thirds of the gap (0.20 and 0.09). They recover that much because tone tracks the quality rating closely (comments on 1-star posts average −0.80 and on 5-star posts 0.86), so the corrections can give extra weight to the highly rated posts that lost the most comments. They cannot recover the rest because, among students who gave the same rating, the most positive comments were still the most likely to go unwritten. All three corrections assume that written and unwritten comments from students with the same ratings are alike, and the ratings hold no information about this difference. The estimates therefore stay too low, and even cluster-aware 95% intervals contain the population value only 72–74% of the time at 30% missing and almost never at 80%.
   - *Workload complaints get written.* If students with something to say about workload are the ones who write, the written comments put the share mentioning workload at 35%, 44%, and 64% instead of 26%. No rating tracks workload (r = −.01 with both ratings), so the corrections barely move these figures (34%, 43%, and 62%).

![Coverage of naive and cluster-aware intervals](figures/coverage.png)

3. **Correcting the bias is not enough; the intervals also have to reflect that students rate the same professors.** Posts about the same professor resemble each other, so 2,000 posts from 150 professors carry less information than 2,000 independent posts. Where the corrections are unbiased, intervals that treat posts as independent are too narrow: for mean tone, naive intervals from the doubly robust estimator and imputation contained the population value only 67–80% of the time, and naive weighting intervals 70–94%. The cluster bootstrap and cluster-aware imputation restored coverage to .94–.97, with intervals up to twice as wide. The gap is smaller for the workload share and the slope, which vary less between professors.

In addition, the doubly robust estimator gave narrower intervals than weighting for the slope at 80% missing (0.10 against 0.12), and imputation overstated the workload share slightly as more comments were missing (by 0.8 points at 50% and 2.3 at 80%), which kept its coverage near .89. All tables are in [`results/`](results).

## Real comment skipping

From 2002 to 2008, RateMyProfessor allowed ratings without a comment (from 2009 on, every post in the sample has one). In those years, 9.4% of 10,327 posts had no comment, and less satisfied students skipped more often: 13.1% for quality ratings of 1–2 against 7.9% for 4–5. A 1 SD lower rating raised the log-odds of skipping by 0.29, controlling for difficulty and year. This is the opposite direction from the simulated "satisfied students skip" scenario and a weaker effect; because the corrections condition on the rating, the direction changes the sign of the bias, not whether it can be corrected.

## Takeaways

- Available ratings can rescue comment summaries only when they capture *why* people skip the comment box. Overall sentiment is largely recoverable from an overall rating; what people write about generally is not, unless the survey also asks a rating question on that topic.
- Because people with something to say are plausibly the ones who write, topic prevalence in open-ended feedback deserves the most caution, and sensitivity analyses for missingness that depends on content are worth reporting.
- Respondents nested within instructors, managers, or teams need cluster-aware intervals; correcting the bias with weights or imputation does not fix the uncertainty.

## Limitations

- The workload measure misses about 40% of comments that discuss workload, so the results describe comments the measure flags rather than workload talk in general.
- The missingness mechanisms are simulated, with a fixed strength (1 SD = 1 log-odds); the real skipping pattern was weaker and in the opposite direction, which is worth exploring further.
- The cluster-aware imputation adds professor-level means to a single-level model rather than fitting a multilevel imputation model.
- The data are a 20,000-post sample of a larger scrape, capped at 20 posts per professor, and RateMyProfessor users are not a random sample of students.

## Reproducing the results

Requires Python 3.10+ and R 4.3+ (developed with Python 3.14 and R 4.6.2; R packages `mice` 3.19.0, `dplyr`, `purrr`, `future`, `furrr`, `tibble`, and `ggplot2`).

```sh
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python python/00_download_data.py            # downloads the 20,000-post sample (about 11 MB)
python python/01_build_features.py           # tone and workload measures (about 2 minutes on Apple silicon)
python python/02_sample_validation.py score  # accuracy of the workload measure (needs the coded samples)
Rscript R/03_simulation.R full               # about 2 hours on 7 cores
Rscript R/04_figures.R
```

`python python/02_sample_validation.py draw` draws the holdout sample for coding; it never overwrites coded files.

## Data and licensing

- **Comments**: the RateMyProfessor sample (He, 2020) is released under CC BY 4.0, but the comments are students' own writing and the file includes professor names, so comment text and comment-level files stay in `data/`, which is not committed. The processed features contain only numbers, with professors replaced by integer IDs.
- **Results**: aggregate tables and simulation replications (estimates only).

## Repository structure

```
python/00_download_data.py       Download the RateMyProfessor sample
python/01_build_features.py      Tone and workload measures (numbers only)
python/02_sample_validation.py   Samples for checking the workload measure, and their accuracy
R/03_simulation.R                Simulation
R/04_figures.R                   Figures
results/                         Summary tables, replications, and validation accuracy
figures/                         Figures shown above
```

## References

- Field, C. A., & Welsh, A. H. (2007). Bootstrapping clustered data. *Journal of the Royal Statistical Society: Series B, 69*(3), 369–390.
- He, J. (2020). *Big data set from RateMyProfessor.com for professors' teaching evaluation* (Version 2) [Data set]. Mendeley Data. https://doi.org/10.17632/fvtfjyvw7d.2
- Little, R. J. A., & Rubin, D. B. (2019). *Statistical analysis with missing data* (3rd ed.). Wiley.
- Loureiro, D., Barbieri, F., Neves, L., Espinosa Anke, L., & Camacho-Collados, J. (2022). TimeLMs: Diachronic language models from Twitter. *Proceedings of the 60th Annual Meeting of the Association for Computational Linguistics: System Demonstrations*, 251–260.
- Robins, J. M., Rotnitzky, A., & Zhao, L. P. (1994). Estimation of regression coefficients when some regressors are not always observed. *Journal of the American Statistical Association, 89*(427), 846–866.
- Rubin, D. B. (1987). *Multiple imputation for nonresponse in surveys*. Wiley.
- van Buuren, S., & Groothuis-Oudshoorn, K. (2011). mice: Multivariate imputation by chained equations in R. *Journal of Statistical Software, 45*(3), 1–67.

## License

Code is released under the MIT License (see `LICENSE`).
