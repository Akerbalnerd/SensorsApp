# SensorsApp

A one-screen iPhone app that shows live readings from the phone's sensors. It needs iOS 17 or later.

| Section | What it shows |
| --- | --- |
| GPS speed | Speed in km/h, mph, m/s or knots, with its accuracy |
| GPS position | Latitude, longitude, altitude, direction of travel, floor, age of the last fix |
| Compass | True and magnetic heading |
| Motion, combined by iOS | Attitude, rotation rate, gravity, acceleration without gravity, calibrated magnetic field, heading |
| Motion, raw sensors | Accelerometer, gyroscope, magnetometer |
| Barometer | Air pressure, height change, altitude above sea level |
| Steps and activity | Activity type, steps, distance, floors, pace, cadence |
| Device | Battery, temperature state, orientation, brightness, proximity, microphone level |

A dash means the phone has no valid reading for that value. Nothing is saved or sent anywhere.

iOS does not let apps read the ambient light sensor or the actual temperature. The app leaves out the
cameras, LiDAR, Face ID, NFC and ultra-wideband because they don't produce simple readings.

## Put it on your iPhone with a Mac

1. Open `SensorsApp.xcodeproj` in Xcode 27.
2. Select the SensorsApp target, open **Signing & Capabilities**, and choose your Apple account under **Team**.
   If Xcode says the bundle identifier is taken, change it to something unique.
3. Connect the iPhone, turn on **Settings > Privacy & Security > Developer Mode**, and press **Run**.
4. If the iPhone blocks the app, trust your account under **Settings > General > VPN & Device Management**.

With a free Apple account the app stops opening after 7 days. Press **Run** again to renew it.

## Without a Mac

Each run of the **Build** workflow on GitHub has a `SensorsApp` download holding `SensorsApp-unsigned.ipa`.
iPhones refuse unsigned apps, so a sideloading tool has to sign it with your Apple account first.

## Simulator

The simulator has no motion hardware, so the app shows fixed sample values there and says so.
