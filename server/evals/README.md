# Evals

How good are Cue's plans, and which model makes the best ones? A script plays made-up people who use the real server for a few weeks. They skip meals, miss workouts, run out of things and change their minds. Then their weeks are checked by code and judged by Claude, and every problem found is looked at a second time before it counts.

It runs on a Claude subscription, never on an API key. It needs `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`), ignores any key there is, and stops if anything but the subscription would pay.

```sh
bun evals run                                  # ten people, with the model Cue uses
bun evals run --people all                     # all thirty, before something big goes out
bun evals run --model claude-sonnet-5-6        # with another one
bun evals compare                              # all runs side by side
bun evals compare <run> <run>
bun evals problems <run> [person]              # what was wrong
bun evals show <run> <person>                  # everything that happened
bun evals again <run>                          # judge the same weeks once more, as a new run
```

| Option | |
|---|---|
| `--people 10` | How many, from the top of `people.ts`. Or `all`, or names: `maya,ben`. |
| `--shop` | Also look up products, prices and stores. Worth it when comparing models. |
| `--plans 2` | How many plans each person gets. |
| `--start 2026-12-28` | The first day, a Monday. Next Monday if left out. Use the same one to compare models. |
| `--at 2` | How many people at once. Each takes about 1 GB of memory. |
| `--upto 80` | Starts nobody new once this much of the subscription's limit is used, in percent. |
| `--judge claude-sonnet-5-6` | Who judges. Keep it the same to compare. |
| `--name fewer-eggs` | What to call the run. The commit and the model if left out. |

## What it costs

A person takes about $5.60 worth of tokens at API prices: $4.25 for two plans and $1.40 for judging them. `--shop` adds $1. It comes out of the subscription's limit, not out of money.

- **Ten people** are enough for everyday changes. The first ten in `people.ts` differ the most and have the most go wrong: in three runs of all thirty they had 26 of the 34 dangerous problems. Their score is within about 2.5 points of what everyone's would show. Rare problems need all thirty.
- **Sonnet judges.** Tried on thirteen people, it found every dangerous problem Opus did, and some that Opus let through. It gives the same verdict as Opus 78% of the time; Opus gives its own again 85% of the time. Haiku is far cheaper but missed five of six dangerous problems. Only compare runs that had the same judge.

A run that stopped goes on where it was with the same command. Runs are kept in `runs`, outside git.

To try a change to a prompt: run, change it, run again with another `--name`, and compare. To add a person, add them to `people.ts`. To add a check, add it to `checks.ts`: it counts for old runs too.
