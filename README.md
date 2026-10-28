# LayerCake

A native macOS app for designing vector artboards, in the spirit of Figma and Sketch.

## Requirements

- macOS 27
- Xcode 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Getting started

The Xcode project is generated from `project.yml`, so it isn't checked in.

```sh
xcodegen generate
open LayerCake.xcodeproj
```

Run `xcodegen generate` again after adding or removing files, or after editing `project.yml`.
