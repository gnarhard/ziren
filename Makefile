# Run from the repo root. `make help` lists the targets.
IOS_SIM ?= iPhone 18 Pro
XCODEBUILD = xcodebuild -project ios-app/Ziren.xcodeproj -scheme Ziren \
	-destination 'platform=iOS Simulator,name=$(IOS_SIM)' \
	-derivedDataPath ios-app/build/DerivedData CODE_SIGNING_ALLOWED=NO

.PHONY: help test contract-check web-test web-run ios-project ios-build ios-test ios-release

help:
	@echo "make test            contract check, Go tests and iOS tests"
	@echo "make contract-check  every contract JSON parses; seed and fixtures validate"
	@echo "make web-test        go vet and go test"
	@echo "make web-run         local server on :8080 with dev sign-in"
	@echo "make ios-project     regenerate ios-app/Ziren.xcodeproj"
	@echo "make ios-build       build the app for the simulator ($(IOS_SIM))"
	@echo "make ios-test        run the app's tests on the simulator"
	@echo "make ios-release     bump the build, test, archive and upload to TestFlight"

test: contract-check web-test ios-test

contract-check:
	find contract -name '*.json' -exec python3 -m json.tool {} /dev/null \;
	go test ./web/internal/contract/

web-test:
	go vet ./... && go test ./...

web-run:
	mkdir -p web/tmp
	cd web && ZIREN_DEV_LOGIN=1 DATABASE_PATH=tmp/ziren.db go run ./cmd/ziren

ios-project:
	cd ios-app && xcodegen generate

ios-build: ios-project
	$(XCODEBUILD) build

ios-test: ios-project
	$(XCODEBUILD) test

# Uploads with altool, never xcodebuild's "upload" destination: see the script.
ios-release:
	ios-app/scripts/release.sh $(ARGS)
