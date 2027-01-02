#!/bin/bash
# 跑一个界面测试用例，把截图取到 build/shots。用法：ui-test.sh <用例名>
set -uo pipefail
cd "$(dirname "$0")/.."
# 同一个用例可能跑几遍（每个主题一遍），结果不能重名。
result="build/$1${TEST_RUNNER_SWELL_IDLE_THEME:+-$TEST_RUNNER_SWELL_IDLE_THEME}${RUN_NAME:+-$RUN_NAME}.xcresult"
xcodebuild test-without-building -project Swell.xcodeproj -scheme Swell -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/dd -resultBundlePath "$result" \
  -only-testing:"SwellUITests/SwellUITests/$1" 2>&1 | tee "build/$1.log" | grep -vE '^ +t = '
status=$?
mkdir -p build/shots
xcrun xcresulttool export attachments --path "$result" --output-path "${result%.xcresult}-attachments"
python3 - "${result%.xcresult}-attachments" <<'PY'
import json, os, re, shutil, sys
root = sys.argv[1]
for test in json.load(open(os.path.join(root, "manifest.json"))):
    for item in test["attachments"]:
        source = os.path.join(root, item["exportedFileName"])
        # 我们自己拍的都以编号或 failure 开头，其余是系统自动附加的。
        name = item["suggestedHumanReadableName"]
        if source.endswith(".png") and re.match(r"(\d\d\w?-|failure)", name):
            shutil.copy(source, os.path.join("build/shots", re.sub(r"[^\w.-]", "_", name.split("_")[0]) + ".png"))
PY
exit $status
