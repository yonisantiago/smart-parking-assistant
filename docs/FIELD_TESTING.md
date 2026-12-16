# Field testing plan

Run these in your own garage after calibrating it. For each, note the floor saved, the confidence, and whether it matched. Unit tests cover the logic with simulated data; these confirm the real sensors and iOS behaviour.

| # | Scenario | How | Expected result |
| --- | --- | --- | --- |
| 1 | Normal arrival | Drive in, park on any floor, walk away. Don't touch the phone. | Within ~30 s of walking: notification "Parking location saved: Floor Px"; widget shows PARKED Px. |
| 2 | Driving up ramps | Park 2+ floors above the entrance. | Correct floor; the session's height is close to the floor's calibrated height. |
| 3 | Driving down ramps | If the garage has basements, park on B2. | Correct floor (negative height). |
| 4 | Every floor | Over a few days, park once on each floor. | Correct floor each time; confidence increases after confirmations. |
| 5 | Walk then elevator | Park high, walk to the elevator, ride down. | The parking floor, not the floor you got off at. |
| 6 | Sitting in the car | Park and stay seated for 4 minutes. | Floor saved after ~3 minutes. |
| 7 | Walking through the garage | Walk into the garage on foot (e.g. coming back to the car). | No new session. Widget still shows the morning's floor. |
| 8 | Leaving the garage | Drive out. | Session marked as left; widget shows "LAST PARKED". |
| 9 | Returning the same day | Drive back in after leaving. | A new session, no duplicate. |
| 10 | Quick in and out | Drive in and out within a few minutes without parking. | No session saved. |
| 11 | GPS lost early | Enter with the phone in a pocket/bag. | Floor saved; possibly "uncertain" with buttons. Never shown as confirmed if uncertain. |
| 12 | Low confidence | Park on a split level or a floor not yet calibrated. | Notification with "Parked on …" buttons; tapping one confirms without opening the app; widget updates. |
| 13 | App suspended | Use other apps before arriving. | Same as scenario 1. |
| 14 | App terminated by iOS | Arrive after the phone has been idle for hours or after heavy app use. | Same as scenario 1 (iOS relaunches the app for the geofence). |
| 15 | App force-quit | Swipe the app away, then arrive. | No detection (iOS limitation). Opening the app restores automation. |
| 16 | Device restart | Restart the phone, unlock it once, then arrive. | Detection works (geofences survive restarts). |
| 17 | Stale widget | Look at the widget the next morning without parking. | "LAST PARKED" with yesterday's time, not "PARKED". |
| 18 | Widget correction | When the widget shows "CONFIRM FLOOR", tap a floor button. | Widget switches to PARKED on that floor. |
| 19 | Battery | Check *Settings > Battery* after a week. | Smart Parking well under 1–2% per day. |

If a scenario fails, open the session in History. The **Height recording** chart shows the height over time, the floor ranges, the green stretch used as the car's resting height, and when walking started:

- Green stretch on the wrong band: the floor ranges are off. Re-calibrate that floor, recording both ends if the deck slopes.
- Green stretch on a ramp or after the walk began: park detection was off. Export the recording (CSV) and share it so the thresholds can be tuned.
- Whole line shifted up or down: the entrance baseline was off (late wake-up). Check the garage's location is set at the car entrance.
