;;; android-cli-tests.el --- ERT tests for android-cli -*- lexical-binding: t; -*-

;;; Commentary:

;; Unit tests for android-cli core helpers and all subcommand modules.

;;; Code:

(require 'ert)
(require 'android-cli)
(require 'android-cli-avd)
(require 'android-cli-sdk)
(require 'android-cli-docs)
(require 'android-cli-create)
(require 'android-cli-analyze)
(require 'android-cli-device)
(require 'android-cli-profiler)
(require 'android-cli-signals)
(require 'android-cli-studio)

(ert-deftest android-cli-core-command-and-sdk-override ()
  "Core command builder passes `--sdk' only when SDK differs from ANDROID_HOME."
  (let ((process-environment (cons "ANDROID_HOME=/env/sdk" process-environment)))
    (cl-letf (((symbol-function 'android-cli-executable)
               (lambda () "/opt/homebrew/bin/android"))
              ((symbol-function 'android-cli-sdk-dir)
               (lambda () "/project/sdk")))
      (should (equal (android-cli-command "info")
                     '("/opt/homebrew/bin/android" "--sdk=/project/sdk" "info"))))
    (cl-letf (((symbol-function 'android-cli-executable)
               (lambda () "/opt/homebrew/bin/android"))
              ((symbol-function 'android-cli-sdk-dir)
               (lambda () "/env/sdk")))
      (should (equal (android-cli-command "info")
                     '("/opt/homebrew/bin/android" "info"))))))

(ert-deftest android-cli-core-clean-and-parse-lines ()
  "Output cleaner normalizes CR/CRLF and extracts distinct trimmed lines."
  (should (equal (android-cli-clean-output "a\r\nb\rc\n") "a\nbc\n"))
  (should (equal (android-cli-parse-lines "  one \r\ntwo\r\none\r\n\n")
                 '("one" "two"))))

(ert-deftest android-cli-avd-backend-and-commands ()
  "AVD backend switches cleanly between `android-cli' and `avdmanager'."
  (let ((android-cli-avd-backend 'auto))
    (cl-letf (((symbol-function 'android-cli-executable)
               (lambda () "/opt/homebrew/bin/android"))
              ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
      (should (eq (android-cli-avd--effective-backend) 'android-cli))
      (should (equal (android-cli-avd--cli-create-command "medium_phone")
                     '("/opt/homebrew/bin/android" "emulator" "create" "medium_phone")))
      (should (equal (android-cli-avd--start-command "Pixel" '("--cold" "--headless"))
                     '("/opt/homebrew/bin/android" "emulator" "start"
                       "--cold" "--headless" "Pixel")))
      (android-cli-avd-select-backend 'avdmanager)
      (should (eq (android-cli-avd--effective-backend) 'avdmanager))))
  (let ((android-cli-avd-backend 'avdmanager))
    (cl-letf (((symbol-function 'android-cli-sdk-tool-path)
               (lambda (tool) (concat "/sdk/" tool))))
      (should (equal (android-cli-avd--sdk-install-command
                      "system-images;android-36;google_apis;arm64-v8a")
                     '("/sdk/sdkmanager"
                       "system-images;android-36;google_apis;arm64-v8a")))
      (should (equal (android-cli-avd--start-command "Pixel")
                     '("/sdk/emulator" "-avd" "Pixel"))))))

(ert-deftest android-cli-avd-parsers ()
  "AVD parsers handle system image inventories and avdmanager profiles."
  (should
   (equal
    (android-cli-avd--parse-system-image-inventory
     "Installed packages:\n\
system-images;android-35;google_apis;x86_64 | 2 | Installed\n\
Available packages:\n\
system-images/android-36/google_apis/arm64-v8a 1.0 Available\r\n")
    '(:installed ("system-images;android-35;google_apis;x86_64")
      :available ("system-images;android-36;google_apis;arm64-v8a"))))
  (should
   (equal
    (android-cli-avd--parse-device-profiles
     "id: 12 or \"pixel_9\"\nid: \"pixel_9_pro\"\n")
    '("pixel_9" "pixel_9_pro"))))

(ert-deftest android-cli-sdk-parse-and-command ()
  "SDK parser separates installed and available packages and builds commands."
  (should
   (equal
    (android-cli-sdk--parse-inventory
     "Installed packages:\n\
  platform-tools  37.0.0  Android SDK Platform-Tools\n\
Available packages:\n\
  platform-tools  37.0.0  Android SDK Platform-Tools\n\
  cmdline-tools/latest  24.0.0  Android SDK Command-line Tools\n")
    '(:installed ("platform-tools")
      :available ("cmdline-tools/latest"))))
  (cl-letf (((symbol-function 'android-cli-executable) (lambda () "/bin/android"))
            ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
    (should
     (equal
      (android-cli-sdk--command
       "install" '("--platform=mac_arm64" "--beta") '("--beta" "platforms/android-36"))
      '("/bin/android" "sdk" "--platform=mac_arm64" "install" "--beta"
        "platforms/android-36")))))

(ert-deftest android-cli-docs-parse-search ()
  "Docs parser extracts numbered titles, kb:// URLs, and summaries."
  (let ((parsed
         (android-cli-docs--parse-search-results
          "Searching docs for: emulator\n\
1. android emulator create\n\
   URL: kb://android/tools/agents/android-cli/commands/emulator_create\n\
   Creates a virtual device.\n\
\n\
2. android emulator list\n\
   URL: kb://android/tools/agents/android-cli/commands/emulator_list\n\
   Lists available virtual devices.\n")))
    (should (= (length parsed) 2))
    (should (equal (plist-get (car parsed) :title) "android emulator create"))
    (should (equal (plist-get (car parsed) :url)
                   "kb://android/tools/agents/android-cli/commands/emulator_create"))
    (should (equal (plist-get (cadr parsed) :title) "android emulator list"))))

(ert-deftest android-cli-create-parse-and-command ()
  "Create module parses template list and builds scaffold commands."
  (should
   (equal
    (android-cli-create--parse-templates
     "https://dl.google.com/android/repository/templates.zip\r\n\
Unzipping build/templates...\r\n\
Template name\tTemplate description\r\n\
empty-activity (default)\tEmpty Activity\r\n\
empty-activity-lightbuild\tEmpty Activity (Experimental)\r\n")
    '("empty-activity" "empty-activity-lightbuild")))
  (cl-letf (((symbol-function 'android-cli-executable) (lambda () "/bin/android"))
            ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
    (should
     (equal
      (android-cli-create--command
       "empty-activity" '("--name=Demo" "--output=/tmp/demo"))
      '("/bin/android" "create" "--name=Demo" "--output=/tmp/demo" "empty-activity")))))

(ert-deftest android-cli-analyze-command ()
  "Analyze module constructs command and detects JSON mode."
  (cl-letf (((symbol-function 'android-cli-executable) (lambda () "/bin/android"))
            ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
    (should (android-cli-analyze--json-p '("--format=json")))
    (should-not (android-cli-analyze--json-p '("--format=textproto")))
    (should
     (equal
      (android-cli-analyze--command "/tmp/app.apk" '("--analysis=permissions" "--format=json"))
      '("/bin/android" "analyze" "--analysis=permissions" "--format=json" "/tmp/app.apk")))))

(ert-deftest android-cli-device-screen-layout-input-remote-commands ()
  "Device, screen, layout, input, and remote commands construct valid arguments."
  (cl-letf (((symbol-function 'android-cli-executable) (lambda () "/bin/android"))
            ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
    (should
     (equal (android-cli-device--hub-command '("--device=emulator-5554" "--codec=avc" "--flat"))
            '("/bin/android" "device" "hub" "--device=emulator-5554" "--codec=avc")))
    (should
     (equal (android-cli-screen--capture-command "/tmp/s.png" '("--device=emu-1" "--annotate"))
            '("/bin/android" "screen" "capture" "--device=emu-1" "--annotate" "--output=/tmp/s.png")))
    (should
     (equal (android-cli-layout--command '("--device=emu-1" "--flat" "--full" "--annotate"))
            '("/bin/android" "layout" "--pretty" "--device=emu-1" "--flat" "--full")))
    (should
     (equal (android-cli-input--command "tap" '("--device=emu-1") "text=OK")
            '("/bin/android" "input" "--device=emu-1" "tap" "text=OK")))
    (should
     (equal (android-cli-remote--command "extend" '("--project=my-gcp") "--duration=30" "res-1")
            '("/bin/android" "device" "remote" "--project=my-gcp"
              "extend" "--duration=30" "res-1")))))

(ert-deftest android-cli-profiler-signals-studio-commands ()
  "Profiler, signals, and studio modules construct accurate CLI commands."
  (cl-letf (((symbol-function 'android-cli-executable) (lambda () "/bin/android"))
            ((symbol-function 'android-cli--sdk-args) (lambda () nil)))
    (should
     (equal
      (android-cli-profiler--command
       "systemtrace" "start"
       '("--device=emu-1" "--package=com.example" "--duration=10" "--gc")
       '("--device=" "--package=" "--duration="))
      '("/bin/android" "profiler" "systemtrace" "start"
        "--device=emu-1" "--package=com.example" "--duration=10")))
    (let ((android-cli-signals-firebase-app "1:123:android:abc"))
      (should
       (equal
        (android-cli-signals--command
         "crashes" "list" '("--timeframe=7d" "--format=json")
         '("--timeframe=" "--format="))
        '("/bin/android" "signals" "crashes" "--firebase-app=1:123:android:abc"
          "list" "--timeframe=7d" "--format=json"))))
    (should
     (equal
      (android-cli-studio--command
       "version-lookup" '("--project=MyApp" "--short")
       '("androidx.compose.ui:ui"))
      '("/bin/android" "studio" "version-lookup" "--project=MyApp" "--short"
        "androidx.compose.ui:ui")))))

(provide 'android-cli-tests)

;;; android-cli-tests.el ends here
