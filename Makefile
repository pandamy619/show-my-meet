SOURCES := ShowMyMeet ShowMyMeetTests

.PHONY: model lint format test security security-selftest build-release

# The speech and voice models the app carries, about 620 MB. The app builds without them but does not transcribe.
model:
	python3 -I scripts/fetch_model.py

lint:
	swiftlint lint --strict --quiet
	xcrun swift-format lint --strict --recursive $(SOURCES)
	./scripts/check_security.sh
	python3 -I scripts/check_privacy_manifest.py
	python3 scripts/check_translations.py

format:
	xcrun swift-format format --in-place --recursive $(SOURCES)
	swiftlint lint --fix --quiet

test:
	rm -rf build/Tests.xcresult
	xcodebuild test -project ShowMyMeet.xcodeproj -scheme ShowMyMeet -destination 'platform=macOS,arch=arm64' \
		-derivedDataPath build -testLanguage en -testRegion US -resultBundlePath build/Tests.xcresult -quiet

# Proves that the checks can fail: breaks a copy of the project in several ways.
security-selftest:
	python3 -I scripts/test_checks.py

security: build-release
	./scripts/check_security.sh build/Build/Products/Release/ShowMyMeet.app
	python3 -I scripts/check_privacy_manifest.py build/Build/Products/Release/ShowMyMeet.app

build-release:
	xcodebuild build -project ShowMyMeet.xcodeproj -scheme ShowMyMeet -configuration Release \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build CODE_SIGN_IDENTITY=- -quiet
