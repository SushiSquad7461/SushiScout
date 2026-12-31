# Compare scout reports with Parallax

Parallax is the video tracker of FRC Team 2102. It follows the robots in the match
video and publishes its results. This trial imports those results. The app then shows
them in a scout report, next to the values of the scout.

## Which file the script reads

Parallax has two formats. The script reads both.

| Format | Where it comes from | Values |
| --- | --- | --- |
| `parallax.showcase.event_export`, version 1 | The download on [the Parallax website](https://parallax.team2102.org/events) | All values in the table below |
| `frc-vision-scorer.scouting-export`, version 2 or 3 | A person who runs Parallax ([guide](https://github.com/Paradox2102/frc-vision-scorer/blob/main/docs/scouting-export/README.md)) | Cycles, average speed, time on opponent side |

On 2026-12-30, the website had the Curie division only in the first format. So the
script downloads that format. For the second format, use `--file`.

## How a result finds a report

The app compares three things:

1. The event code of the report and the event key of The Blue Alliance. Capitals do
   not matter.
2. The match number. Scout reports have only qualification matches, so the app does
   not use the playoff results.
3. The team number.

If the team is not in that match, the app names the robots that are. This often
shows a wrong team number or a wrong match number in the report.

## What the values mean

| Tracker | Scout value next to it |
| --- | --- |
| Fuel points (estimate) | Auto fuel plus teleop fuel |
| Shots seen | None |
| Cycles | None |
| Average speed | Drivetrain speed rating |
| Time on defense | Defense rating |
| Time on opponent side | None |

- Fuel points are an estimate. Parallax divides the official score of the alliance
  between the robots. Scouts count pieces. A piece in an inactive hub gives no
  points, so the two numbers can differ when both are correct.
- The website does not say if its cycles include auto. The numbers fit auto and
  teleop together, so the script adds the two for the second format.
- The tracker loses robots, and it can mix up two robots. The app shows the tracked
  time. It shows a warning below 30 seconds.

## Use it

```
python scripts/parallax.py check 2026cur      # download, and show a summary
python scripts/parallax.py publish 2026cur    # send it to every app
python scripts/parallax.py remove 2026cur     # take it away again
```

`check` sends nothing. Before the first `publish`, deploy `firestore.rules`. Without
the new rule, no app can read the results.

## Where the data is

The results are in `vision_results/{event key}`, as one JSON string. All teams read the
same document, because the data is public. No app can write it. The script never reads
or writes a scout report, and the Sheets export does not use this data.

## License

The code of Parallax has the AGPL-3.0 license. Do not copy it into this repository.
This script reads only the published data. Parallax does not name a license for that
data, so the app shows the source, and this repository holds no copy of the data. Ask
Team 2102 before you publish the data to all users.

## Another season

`METRICS` in `scripts/parallax.py` connects a tracker value to the fields of a game.
Add the new season there. The app needs no change.
