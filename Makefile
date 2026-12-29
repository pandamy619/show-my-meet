SOURCES := ShowMyMeet DownloadShared ModelDownloader ShowMyMeetTests

.PHONY: engine model speech-model lint format test security security-selftest build-release

# llama.cpp as a static library, which the app needs to build. Downloads 41 MB and needs CMake.
engine:
	python3 -I scripts/build_engine.py

# The voice models the app carries, and a check of the speech model. The app builds without them but does not transcribe.
model:
	python3 -I scripts/fetch_model.py

# The speech model, about 240 MB. There is no ready Core ML version, so it is converted here: downloads about 1.3 GB of
# weights and tools into build/convert and needs Python 3.12.
speech-model:
	python3.12 -m venv build/convert/venv
	build/convert/venv/bin/pip install --quiet --disable-pip-version-check -r scripts/convert_requirements.txt
	build/convert/venv/bin/pip install --quiet --disable-pip-version-check --no-deps \
		git+https://github.com/salute-developers/GigaAM.git@323ca6982c2238f9a7dd728e769dce09e1bcb908
	build/convert/venv/bin/python scripts/convert_speech_model.py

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
