# Next Set 2

A strength and physique log for iPhone, on iOS 18 or later. It has no account, no ads and no tracking, and makes no internet connection of its own. Records stay on the phone.

- `TrainingLog`: the app. `Tests`: unit tests. `Tests/UI`: interface tests, which use made-up data.
- `project.yml`: the Xcode project, generated with XcodeGen.
- `.github/workflows/build.yml`: runs the tests on iOS 18 and iOS 26, and packages an unsigned IPA.
- `scripts/linux_check/run.sh test`: type-checks the app and runs the logic tests without a Mac.

Exercise names come from [RepDB](https://repdb.co) and are downloaded during the build. Its licence is included in the app.

The source is here so that it can be built and tested in the open. No licence to reuse it is given.
