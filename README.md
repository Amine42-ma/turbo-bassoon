# TURBO ARENA — Rocket-car soccer (Godot 4.4)

3D car football: 3 hand-modelled cars (Striker / Volt / Titan), a stadium with glass walls, stands, LED boards and goals,
bots with 3 difficulty levels, 1v1 / 2v2 / 3v3, boost pads, jump + dodge flips, touch controls for phones.
All 3D models were generated with Blender scripts (`tools/`), everything else is GDScript.

## الحصول على ملف APK (بدون جودوت وبدون كمبيوتر)

الطريقة من الهاتف مباشرة:

1. أنشئ مستودعاً جديداً على GitHub (New repository).
2. من **Add file ▸ Upload files** ارفع ملف **`turbo-arena.zip`** كما هو (لا تفكّه) وملف **`build-apk.yml`** ثم Commit.
3. افتح ملف `build-apk.yml` في المستودع ▸ أيقونة القلم (Edit) ▸ غيّر اسم الملف في الأعلى إلى
   `.github/workflows/build-apk.yml` ▸ Commit changes.
   (أو: Add file ▸ Create new file ▸ اكتب الاسم `.github/workflows/build-apk.yml` والصق محتوى الملف.)
4. افتح تبويب **Actions** ▸ سيبدأ البناء تلقائياً (أو Run workflow). يستغرق 8–15 دقيقة.
5. بعد النجاح افتح التشغيلة ▸ قسم **Artifacts** ▸ حمّل **TurboArena-apk** (ملف ZIP يحتوي `TurboArena.apk`) ▸ ثبّت التطبيق.

إن رفعت محتوى المشروع مفكوكاً (مع مجلد `.github`) يعمل بالطريقة نفسها بدون ملف ZIP.

الـ APK موقّع بمفتاح debug وهو صالح للتثبيت المباشر على الهاتف (يلزم السماح بالتثبيت من مصادر غير معروفة).
لإصدار على Google Play تحتاج مفتاح release خاصاً بك.

## Building the APK yourself
* Open the folder in Godot 4.4.1, install the Android export template, **Project ▸ Export ▸ Android ▸ Export Project**.
* Or run the GitHub workflow in `.github/workflows/build-apk.yml` (Godot 4.4.1 headless + Android SDK, debug-signed APK).

## Controls
| Action | Keyboard | Touch |
|---|---|---|
| Drive / steer | W A S D or arrows | left joystick (auto-gas option) |
| Jump / double-jump / flip | Space | JUMP |
| Boost | Shift or E | BOOST |
| Drift / air roll | Ctrl, Q or Alt | SLIDE |
| Ball cam | C | CAM |
| Pause | Esc / P | pause button |

Gamepad is supported too (left stick, A jump, B or X boost, bumpers slide, Y camera, Start pause).

## Project layout
* `scripts/` — game code (`game.gd` match rules, `car.gd` arcade car physics, `ball.gd`, `bot.gd` AI, `hud.gd`, `menu.gd`, `touch_controls.gd`)
* `assets/models/` — generated `.glb` models · `assets/textures/` · `assets/sfx/`
* `tools/` — Python scripts that regenerate models, textures and sounds
  (`pip install bpy numpy pillow` then `python3 tools/build_models.py assets/models`, `python3 tools/build_arena.py assets/models`,
  `python3 tools/make_textures.py assets/textures`, `python3 tools/make_sounds.py assets/sfx`).
