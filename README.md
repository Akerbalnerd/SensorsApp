# SensorsApp

An iPhone app that shows live readings from the phone's sensors. It needs iOS 17 or later.

- **My page** holds the measurements you choose. Tap **Edit**, then drag measurements in from the tray, drag
  tiles to rearrange them, or drag a tile back to the tray to remove it. You can also touch and hold a row on
  any other page and choose **Add to My page**.
- **Location** has GPS speed, GPS position and the compass.
- **Motion** has the combined and raw motion sensors.
- **Phone** has the barometer, steps and activity, and device readings.
- **3D Scan** makes 3D models with the front TrueDepth camera or the back LiDAR.

The gear button opens Settings, where you choose a display mode:

- **Standard** uses plain iPhone lists.
- **LCARS** looks like the computer panels in Star Trek: The Next Generation.
- **Tricorder** looks like the handheld scanner from the same show. The keys choose what its screen shows, and
  the lights show which sensors are delivering readings.
- **Rivian style** is an illustrated dashboard inspired by Rivian's vehicles. The scenery moves at your GPS speed,
  and it switches between day and night with the phone's light and dark mode.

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

A dash means the phone has no valid reading for that value. Readings are never saved, and nothing is sent anywhere.

iOS does not let apps read the ambient light sensor or the actual temperature. The app leaves out
Face ID, NFC and ultra-wideband because they don't produce simple readings.

## 3D scanning

Use the **front camera** for faces and objects up to about half a meter, 25 to 40 cm away. Use the **back LiDAR**
for furniture and rooms. It needs an iPhone Pro. Its depth image is too coarse for small objects.

For the most accurate scan:

- Move slowly, and keep part of what you already scanned in view.
- Finish where you started. The app then lines up the whole scan again, which removes most of the drift.
- Lower **Ignore beyond** until the background disappears. This matters most if you turn the object, not the phone.
- Avoid black, shiny and see-through surfaces. They reflect too little of the sensor's light.
- Correct the size once per sensor: scan something of known length, tap **Measure**, tap both ends, then
  **Correct size**. The app applies the same correction to every later scan with that sensor.

Scans stay on the phone. You can share them as PLY, with colors, or STL for 3D printing. Both are in millimeters.

The scanning code in `SensorsApp/Scanner/Engine` is tested on computed shapes, where the exact error is known. With
estimated sensor noise, a head-sized object comes out within about 0.2 mm on average with the front camera, and a
4 × 5 m room within 3 to 6 mm with the LiDAR. Real sensors also have errors that the tests don't cover, so expect more.

## Put it on your iPhone with a Mac

1. Open `SensorsApp.xcodeproj` in Xcode 27 or later. Use an Xcode that is at least as new as the iPhone's iOS
   version, so an iPhone on the iOS 27.3 beta needs Xcode 27.3, which runs on macOS 26.6 or later. An older
   Xcode may refuse to install on a newer iOS.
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
It has no depth sensors either, so **3D Scan** scans a computed head.

The Debug build is optimized, because scanning is too slow without it.
