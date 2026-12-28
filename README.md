# SensorsApp

An iPhone app that shows live readings from the phone's sensors. It needs iOS 17 or later.

- **My page** holds the measurements you choose. Tap **Edit**, then drag measurements in from the tray, drag
  tiles to rearrange them, or drag a tile back to the tray to remove it. You can also touch and hold a row on
  any other page and choose **Add to My page**.
- **Location** has GPS speed, GPS position and the compass.
- **Motion** has the combined and raw motion sensors.
- **Phone** has the barometer, steps and activity, and device readings.
- **Tools** has everything that needs its own screen, including the 3D scanner. They are described below.

The gear button opens Settings, where you choose a display mode:

- **Standard** uses plain iPhone lists.
- **LCARS** looks like the computer panels in Star Trek: The Next Generation.
- **Tricorder** looks like the handheld scanner from the same show. The keys choose what its screen shows, and
  the lights show which sensors are delivering readings.
- **Rivian style** is an illustrated dashboard inspired by Rivian's vehicles. The scenery moves at your GPS speed,
  and it switches between day and night with the phone's light and dark mode.
- **Terminal** lists every reading as a line of text on one page, which replaces the first four tabs. The button at the top
  right turns the microphone level and the proximity sensor on, and sets the speed unit. All motion and location sensors
  run in this mode, so it uses more battery than a page with a few readings.

| Section | What it shows |
| --- | --- |
| GPS speed | Speed in km/h, mph, m/s or knots, with its accuracy |
| GPS position | Latitude, longitude, altitude, direction of travel, floor, age of the last fix |
| Compass | True and magnetic heading |
| Motion, combined by iOS | Attitude, rotation rate, gravity, acceleration without gravity, calibrated magnetic field, heading |
| Motion, raw sensors | Accelerometer, gyroscope, magnetometer |
| Barometer | Air pressure, cabin altitude, height change, altitude above sea level |
| Steps and activity | Activity type, steps, distance, floors, pace, cadence |
| Device | Battery, temperature state, orientation, brightness, proximity, microphone level |

A dash means the phone has no valid reading for that value. Readings are only saved when you record them. Nothing is sent
anywhere, except that **Distance to iPhone** exchanges a random identifier with the other iPhone.

iOS does not let apps read the ambient light sensor, the air temperature or a list of Wi-Fi networks.

## Tools

| Tool | What it does | Good to know |
| --- | --- | --- |
| Recording | Saves any readings up to 10 times a second, shows graphs and shares a CSV file | Pauses while the app is in the background, unless a Live Activity is on |
| Drive | 0–50 and 0–100 km/h or 0–60 mph time, top speed, g-force | GPS gives about one speed a second, so times are off by a few tenths |
| Flight | Speed, altitude, climb, cabin pressure, bumps, flight time and time left | Works in airplane mode. See below |
| Live Activity | One main reading and up to three more on the lock screen and in the Dynamic Island | Works in airplane mode. See below |
| Rangefinder | Distance to what you aim at, in four ways | See below |
| Distance to iPhone | Distance to another iPhone, using ultra-wideband | Both need this app open on that page, and an iPhone 11 or later, but not an SE or 16e |
| 3D Scan | 3D models of objects and rooms | See below |
| Metal detector | Change in the magnetic field, with ticks | Only iron, steel and magnets, within centimeters |
| Sound spectrum | Live frequencies and the strongest tone | |
| Light meter | Brightness in lux from the camera's exposure | An estimate, with a correction to match a real meter |
| Heart rate | Pulse from a fingertip on the camera and flash | For fun, not a medical device |
| Bluetooth scanner | Nearby devices and their signal strength | Many devices hide their name |
| Infrared spotter | Shows the light of a TV remote on the front or back camera | Most iPhone cameras filter infrared out, so it may stay dark. It doesn't show heat |
| Radiation counter | Counts bright specks while the camera is covered | Experimental and not checked against a real source. It can't tell whether a place is safe |

None of them needs a paid Apple developer account.

### Flight

It needs no connection, but the phone has to see satellites, so sit at a window and hold it close to the glass. The first
fix can take several minutes in airplane mode. The cabin pressure and the bumps work in any seat.

- **GPS altitude** is the plane's height above sea level. **Cabin altitude** is the height where outdoor air would be as
  thin as the air in the cabin. Pilots and seat screens show an altitude based on air pressure, which can differ from
  GPS by hundreds of meters.
- **Bank** comes from how quickly the direction changes. **Bumps** need the phone to lie still, such as on the tray table.
- The **outside air** and the speed compared with sound are estimates from a standard atmosphere and ignore wind.
- **Time left** assumes a straight line at the current speed, so the real flight takes longer. The 7,954 airports in the
  app are from [airportsdata](https://pypi.org/project/airportsdata/). Its license is in `AIRPORTS-LICENSE.txt`.
- The app notices takeoff above 234 km/h and landing below 144 km/h, so fast trains count too. If GPS misses the takeoff,
  choose **Took off now** in the menu.
- Measuring pauses while the phone is locked, unless a Live Activity is on. The distance then continues in a straight line, but bumps and the highest
  values from that time are missing. The page keeps the screen on, which uses battery.

To save the whole flight as graphs, record **GPS speed**, **GPS altitude** and **Cabin altitude** once a second.

If you install with a free Apple account, install shortly before you travel and open the app once while you have a
connection. It stops opening after 7 days, which may be before the flight home.

### Live Activity

Turn on **Show Live Activity** in **Tools > Live Activity** and choose the readings there. The main reading is also in
the Dynamic Island. Touch and hold the island to see the others.

- The app updates it on the phone itself, so it needs no connection. iOS decides how often it shows a new value.
- iOS only lets the app go on in the background while it uses GPS, so GPS stays on whatever you choose. This uses more
  battery. Closing the app in the app switcher stops the updates. After a minute without any, the Live Activity says so.
- Recordings and the Flight tool go on while the phone is locked too.
- iOS ends a Live Activity after 8 hours. Opening the app replaces one that is over an hour old, so on a longer flight
  open the app once along the way.
- Removing it from the lock screen turns it off. While it is turned on, it comes back whenever you open the app.
- The time left, distance left and arrival need a destination, which you choose in the Flight tool.
- Readings with X, Y and Z show their overall strength. The microphone, proximity sensor and screen brightness are left
  out, because they don't work in the background.

### Rangefinder

- **LiDAR** is the most accurate, up to about 5 m.
- **Two lenses** compares the main and telephoto cameras. The phone supplies the exact distance between its lenses.
  They are so close together that the error grows with the square of the distance. Assuming lenses 2 cm apart, expect
  about 0.2 m at 5 m, 0.8 m at 10 m and 3 m at 20 m after **Match the lenses**, and about three times that before. The
  app shows the likely range with every reading.
- **Size** works at any distance if you know how tall the target is.
- **Tilt** uses the phone's height and angle, for a point on level ground.

The error ranges are estimates that haven't been checked on a real phone. The matching itself is tested on computed
pictures, where it finds the shift to within a twentieth of a pixel.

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
2. Select the SensorsApp target, open **Signing & Capabilities**, and choose your Apple account under **Team**. Do the
   same for the SensorsAppWidgets target, which draws the Live Activity. If Xcode says the bundle identifier is taken,
   change it to something unique. The one of SensorsAppWidgets has to be the same with `.Widgets` after it.
3. Connect the iPhone, turn on **Settings > Privacy & Security > Developer Mode**, and press **Run**.
4. If the iPhone blocks the app, trust your account under **Settings > General > VPN & Device Management**.

With a free Apple account the app stops opening after 7 days. Press **Run** again to renew it.

## Without a Mac

Each run of the **Build** workflow on GitHub has a `SensorsApp` download holding `SensorsApp-unsigned.ipa`.
iPhones refuse unsigned apps, so a sideloading tool has to sign it with your Apple account first.

## Simulator

The simulator has no motion hardware, so the app shows sample values there and says so. The tools do the same.
It has no depth sensors either, so **3D Scan** scans a computed head.

**Run** uses the Release build, which is smaller and faster. The Debug build is optimized too, because scanning is too
slow without it.

## Power use

GPS, the compass and the motion sensors only run while a page, a recording or the Live Activity needs them. Each page says what it needs with
`needsSensors`. Views redraw only when a value they read changes, so prefer `sensors.speed` and `sensors.second` to
`sensors.now`, which changes ten times a second. The **Build** workflow prints the processor and memory use of My page.
