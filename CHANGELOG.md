# Changelog

## Unreleased

### Added

- The drill inspection example now shows a text summary of each blade, including missing photos and pending tooth selections. The user can copy it without attaching images.

### Fixed

- Performance metrics retain the native frame timestamp in milliseconds. An invalid measurement no longer drops the entire frame.

## 0.6.5

- Baseline for the drill inspection example in this repository. The example groups photos by blade and stores the selected tooth indices with the task.
- This is the [existing plugin version](https://github.com/afishing/yolo_flutter_app_dev/blob/f0976e8f5a8c2b0d5721bc1375f23e40db74ba37/pubspec.yaml) used by the example, not a new package publication.
