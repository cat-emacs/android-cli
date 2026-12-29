;;; android-cli.el --- Emacs interface for Google's Android CLI -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cat Emacs

;; Author: Cat Emacs
;; Keywords: tools processes android
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.1") (transient "0.3.0"))
;; URL: https://github.com/cat-emacs/android-cli

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs; see the file COPYING.  If not, write to the
;; Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
;; Boston, MA 02110-1301, USA.

;;; Commentary:

;; Standalone Emacs interface for Google's official `android' CLI.
;; Covers AVD management, SDK packages, Android Knowledge Base docs,
;; project scaffolding, artifact analysis, device mirroring and remote
;; reservations, screenshots, layout inspection, UI input, profiling,
;; Crashlytics signals, Android Studio bridging, and account auth.
;;
;; No Android project or Gradle installation is required; optional
;; integrations with `adb' and `android-project' are used when loaded.

;;; Code:

(require 'cl-lib)
(require 'comint)
(require 'seq)
(require 'subr-x)
(require 'transient)

(declare-function adb-executable "adb" ())
(declare-function adb-read-device "adb" (&optional prompt))
(declare-function android-current-application-id "android-project" (&optional root))
(declare-function android-root "android-project" (&optional dir))

(defgroup android-cli nil
  "Emacs interface for Google's Android CLI."
  :prefix "android-cli-"
  :group 'applications)

(defcustom android-cli-program "android"
  "Executable name or path for the Android CLI (`android')."
  :type 'string
  :group 'android-cli)

(defcustom android-cli-sdk-directory nil
  "Optional Android SDK directory override.
When nil, `android-cli-sdk-dir' inspects `local.properties',
`ANDROID_HOME', and `ANDROID_SDK_ROOT'."
  :type '(choice (const :tag "Auto-detect" nil) directory)
  :group 'android-cli)

(defcustom android-cli-sdk-tool-subdirs
  '("emulator" "cmdline-tools/latest/bin" "tools" "platform-tools")
  "Subdirectories inside the Android SDK searched for fallback SDK tools."
  :type '(repeat string)
  :group 'android-cli)

(defcustom android-cli-sdk-tool-extensions '("" ".bat" ".exe")
  "Executable file extensions tried when locating fallback SDK tools."
  :type '(repeat string)
  :group 'android-cli)

(defvar android-cli--exclusive-processes nil
  "Symbols identifying long-running background processes started by android-cli.")

(defun android-cli--log (format-string &rest args)
  "Log an `android-cli' message formatted from FORMAT-STRING and ARGS."
  (apply #'message (concat "android-cli: " format-string) args))

(defun android-cli-clean-output (output)
  "Normalize CR and CRLF line endings in command OUTPUT."
  (string-replace "\r" "" (string-replace "\r\n" "\n" (or output ""))))

(defun android-cli-parse-lines (output)
  "Return distinct non-empty trimmed lines from command OUTPUT."
  (delete-dups
   (seq-filter
    (lambda (line) (not (string-empty-p line)))
    (mapcar #'string-trim
            (split-string (android-cli-clean-output output) "\n" t)))))

(defun android-cli-project-root ()
  "Return the current Android project root if detectable, or nil."
  (or (and (fboundp 'android-root)
           (ignore-errors (android-root)))
      (locate-dominating-file
       default-directory
       (lambda (dir)
         (or (file-exists-p (expand-file-name "local.properties" dir))
             (file-exists-p (expand-file-name "settings.gradle" dir))
             (file-exists-p (expand-file-name "settings.gradle.kts" dir)))))))

(defun android-cli-sdk-dir ()
  "Determine the Android SDK directory, or return nil when unset."
  (or
   (when-let* ((root (android-cli-project-root))
               (props (expand-file-name "local.properties" root))
               ((file-exists-p props)))
     (with-temp-buffer
       (insert-file-contents props)
       (goto-char (point-min))
       (when (re-search-forward "^sdk\\.dir=\\(.*\\)" nil t)
         (let ((dir (string-trim (match-string 1))))
           (and (file-directory-p dir) dir)))))
   (and (stringp android-cli-sdk-directory)
        (not (string-empty-p android-cli-sdk-directory))
        android-cli-sdk-directory)
   (let ((home (getenv "ANDROID_HOME")))
     (and home (not (string-empty-p home)) home))
   (let ((root (getenv "ANDROID_SDK_ROOT")))
     (and root (not (string-empty-p root)) root))))

(defun android-cli--sdk-tool-subdirs (sdk-dir)
  "Return candidate tool subdirectories inside SDK-DIR."
  (let* ((cmdline (expand-file-name "cmdline-tools" sdk-dir))
         (versioned
          (when (file-directory-p cmdline)
            (mapcar (lambda (dir)
                      (file-relative-name (expand-file-name "bin" dir) sdk-dir))
                    (seq-filter
                     #'file-directory-p
                     (directory-files cmdline t "^[^.]" t))))))
    (delete-dups (append android-cli-sdk-tool-subdirs versioned))))

(defun android-cli-sdk-tool-path (name)
  "Find full path to fallback SDK tool NAME, or signal an error."
  (let ((sdk-dir (or (android-cli-sdk-dir)
                     (error "No Android SDK directory found"))))
    (or (cl-loop for subdir in (android-cli--sdk-tool-subdirs sdk-dir)
                 thereis (cl-loop for ext in android-cli-sdk-tool-extensions
                                  for path = (expand-file-name
                                              (concat name ext)
                                              (expand-file-name subdir sdk-dir))
                                  when (file-exists-p path)
                                  return path))
        (error "Can't find SDK tool: %s in %s" name sdk-dir))))

(defun android-cli-executable ()
  "Return the resolved Android CLI executable path, or nil if unavailable."
  (or (and (stringp android-cli-program)
           (not (string-empty-p android-cli-program))
           (executable-find android-cli-program))
      (ignore-errors (android-cli-sdk-tool-path "android"))))

(defun android-cli-require-executable ()
  "Return the Android CLI executable path or signal an error."
  (or (android-cli-executable)
      (error "Can't find Android CLI executable: %s" android-cli-program)))

(defun android-cli--sdk-args ()
  "Return `--sdk' arguments when the resolved SDK differs from ANDROID_HOME."
  (let ((sdk-dir (android-cli-sdk-dir))
        (env-sdk (getenv "ANDROID_HOME")))
    (when (and sdk-dir
               (not (string-empty-p sdk-dir))
               (not (equal sdk-dir env-sdk)))
      (list (format "--sdk=%s" sdk-dir)))))

(defun android-cli-command (&rest args)
  "Build an Android CLI command vector starting with the executable and ARGS."
  (cons (android-cli-require-executable)
        (append (android-cli--sdk-args) args)))

(defun android-cli-run-command (program &rest args)
  "Run PROGRAM synchronously with ARGS and return (STATUS . OUTPUT)."
  (with-temp-buffer
    (let ((status (apply #'call-process program nil (current-buffer) nil args)))
      (cons status (android-cli-clean-output (buffer-string))))))

(defun android-cli-run (&rest args)
  "Run Android CLI synchronously with ARGS and return (STATUS . OUTPUT)."
  (apply #'android-cli-run-command (apply #'android-cli-command args)))

(defun android-cli-run-with-input (input program &rest args)
  "Run PROGRAM with ARGS, passing INPUT on standard input."
  (let ((input-file (make-temp-file "android-cli-input")))
    (unwind-protect
        (progn
          (with-temp-file input-file
            (insert input))
          (with-temp-buffer
            (let ((status (apply #'call-process program
                                 input-file (current-buffer) nil args)))
              (cons status (android-cli-clean-output (buffer-string))))))
      (delete-file input-file))))

(defun android-cli-display-output (title output &optional mode)
  "Display OUTPUT in a read-only buffer named TITLE.
When MODE is a major mode function, activate it and enable read-only mode."
  (let ((buffer (get-buffer-create title)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (android-cli-clean-output output)))
      (goto-char (point-min))
      (if (functionp mode)
          (progn
            (funcall mode)
            (read-only-mode 1))
        (special-mode)))
    (pop-to-buffer buffer)))

(defun android-cli-start-comint
    (command buffer-name process-name success-message failure-message
             &optional callback)
  "Run COMMAND asynchronously in comint buffer BUFFER-NAME as PROCESS-NAME.
Log SUCCESS-MESSAGE and invoke CALLBACK on exit 0, or display the buffer
and log FAILURE-MESSAGE on failure."
  (let ((buffer (get-buffer-create buffer-name)))
    (when (get-buffer-process buffer)
      (user-error "A command is already running in %s" buffer-name))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "$ " (mapconcat #'shell-quote-argument command " ") "\n\n"))
      (comint-mode))
    (apply #'make-comint-in-buffer
           process-name buffer (car command) nil (cdr command))
    (let ((process (get-buffer-process buffer)))
      (set-process-query-on-exit-flag process nil)
      (set-process-sentinel
       process
       (lambda (proc _event)
         (when (memq (process-status proc) '(exit signal))
           (if (zerop (process-exit-status proc))
               (progn
                 (message "%s" success-message)
                 (when callback
                   (funcall callback)))
             (pop-to-buffer (process-buffer proc))
             (message "%s" failure-message)))))
      (display-buffer buffer)
      process)))

(defun android-cli-start-exclusive (name command &rest args)
  "Start COMMAND named NAME with ARGS unless already running."
  (let ((process-symbol (intern name)))
    (unless (memq process-symbol android-cli--exclusive-processes)
      (let* ((buffer (get-buffer-create name))
             (process (apply #'start-process name buffer command args)))
        (set-process-query-on-exit-flag process nil)
        (set-process-sentinel
         process
         (lambda (proc _event)
           (when (memq (process-status proc) '(exit signal))
             (setq android-cli--exclusive-processes
                   (delq (intern (process-name proc))
                         android-cli--exclusive-processes))
             (unless (zerop (process-exit-status proc))
               (android-cli--log "%s exited with status %d"
                                 (process-name proc)
                                 (process-exit-status proc))))))
        (push process-symbol android-cli--exclusive-processes)
        process))))

(defun android-cli-run-adb (&rest args)
  "Run adb with ARGS using `adb', variable `exec-path', or SDK fallback."
  (let ((adb (or (and (fboundp 'adb-executable)
                      (ignore-errors (adb-executable)))
                 (executable-find "adb")
                 (ignore-errors (android-cli-sdk-tool-path "adb")))))
    (unless adb
      (error "Can't find adb executable"))
    (apply #'android-cli-run-command adb args)))

(defun android-cli-read-device (&optional prompt allow-empty)
  "Prompt for an Android device serial with PROMPT.
When ALLOW-EMPTY is non-nil, empty input means automatic selection."
  (or (and (not allow-empty)
           (fboundp 'adb-read-device)
           (ignore-errors (adb-read-device prompt)))
      (let* ((res (ignore-errors (android-cli-run-adb "devices")))
             (serials
              (when (and res (zerop (car res)))
                (delq nil
                      (mapcar
                       (lambda (line)
                         (when (string-match
                                "^\\([^[:space:]]+\\)[ \t]+device\\b" line)
                           (match-string 1 line)))
                       (split-string (cdr res) "\n" t))))))
        (cond
         ((and (not allow-empty) (= (length serials) 1))
          (car serials))
         (serials
          (completing-read (or prompt "Android device: ")
                           serials nil (not allow-empty)))
         (allow-empty
          (read-string (or prompt "Android device (blank for auto): ")))
         (t
          (read-string (or prompt "Android device serial: ")))))))

(defun android-cli-default-package ()
  "Return the current project application ID when available, or nil."
  (and (fboundp 'android-current-application-id)
       (ignore-errors (android-current-application-id))))

(defun android-cli-json-mode ()
  "Return a suitable major mode function for displaying JSON buffers."
  (cond
   ((fboundp 'json-ts-mode) #'json-ts-mode)
   ((fboundp 'json-mode) #'json-mode)
   ((fboundp 'js-json-mode) #'js-json-mode)
   (t #'special-mode)))

;;; Core commands

;;;###autoload
(defun android-cli-info ()
  "Display `android info' environment details."
  (interactive)
  (let* ((result (android-cli-run "info"))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output "*android-cli-info*" output)
      (error "Failed to query Android CLI info:\n%s" output))))

;;;###autoload
(defun android-cli-auth-status ()
  "Display the currently signed-in Android CLI account."
  (interactive)
  (let* ((result (android-cli-run "auth" "status"))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output "*android-cli-auth*" output)
      (error "Failed to query Android CLI auth status:\n%s" output))))

;;;###autoload
(defun android-cli-auth-login (&optional no-keyring)
  "Sign in to Google services for Android CLI.
With prefix argument NO-KEYRING, pass `--no-use-keyring'."
  (interactive "P")
  (android-cli-start-comint
   (apply #'android-cli-command
          (append '("auth" "login")
                  (and no-keyring '("--no-use-keyring"))))
   "*android-cli-auth-login*"
   "android-cli-auth-login"
   "Signed in to Android CLI"
   "Failed to sign in to Android CLI"))

;;;###autoload
(defun android-cli-auth-logout ()
  "Sign out of Google services for Android CLI."
  (interactive)
  (when (yes-or-no-p "Log out from Android CLI Google services? ")
    (let* ((result (android-cli-run "auth" "logout"))
           (status (car result))
           (output (cdr result)))
      (if (zerop status)
          (message "Logged out from Android CLI")
        (error "Failed to log out from Android CLI:\n%s" output)))))

;;;###autoload
(defun android-cli-update ()
  "Update Android CLI to the latest version."
  (interactive)
  (when (yes-or-no-p "Run `android update' now? ")
    (android-cli-start-comint
     (android-cli-command "update")
     "*android-cli-update*"
     "android-cli-update"
     "Updated Android CLI"
     "Failed to update Android CLI")))

;;;###autoload (autoload 'android-cli-auth "android-cli" nil t)
(transient-define-prefix android-cli-auth ()
  "Manage Google authentication for Android CLI."
  ["Account"
   ("s" "Status" android-cli-auth-status)
   ("l" "Login" android-cli-auth-login)
   ("o" "Logout" android-cli-auth-logout)])

;; Submodule autoloads
(autoload 'android-cli-avd "android-cli-avd"
  "Create and manage Android Virtual Devices." t)
(autoload 'android-cli-avd-start "android-cli-avd"
  "Launch an Android emulator." t)
(autoload 'android-cli-sdk "android-cli-sdk"
  "Manage Android SDK packages." t)
(autoload 'android-cli-docs "android-cli-docs"
  "Search and read official Android documentation." t)
(autoload 'android-cli-docs-search "android-cli-docs"
  "Search official Android documentation." t)
(autoload 'android-cli-create "android-cli-create"
  "Create a new Android project from templates." t)
(autoload 'android-cli-analyze "android-cli-analyze"
  "Analyze an APK, AAB, AAR, or JAR artifact." t)
(autoload 'android-cli-device "android-cli-device"
  "Manage devices, remote reservations, screen, layout, and input." t)
(autoload 'android-cli-profiler "android-cli-profiler"
  "Profile Android apps and devices." t)
(autoload 'android-cli-signals "android-cli-signals"
  "Query Crashlytics crashes and heap dumps." t)
(autoload 'android-cli-studio "android-cli-studio"
  "Interact with a running Android Studio instance." t)

;;;###autoload (autoload 'android-cli "android-cli" nil t)
(transient-define-prefix android-cli ()
  "Top-level Transient menu for Google's Android CLI."
  ["SDK & Virtual Devices"
   ("v" "AVD / Emulator" android-cli-avd)
   ("k" "SDK Manager" android-cli-sdk)]
  ["Project & Docs"
   ("d" "Docs (Knowledge Base)" android-cli-docs)
   ("a" "Analyze APK/AAB/AAR" android-cli-analyze)
   ("n" "Create new project" android-cli-create)]
  ["Device & Diagnostics"
   ("D" "Device, Screen, Layout & Input" android-cli-device)
   ("p" "Profiler (Trace/Heap/LeakCanary)" android-cli-profiler)
   ("g" "Signals (Crashlytics)" android-cli-signals)]
  ["Studio & Environment"
   ("s" "Android Studio bridge" android-cli-studio)
   ("A" "Auth / Account" android-cli-auth)
   ("i" "CLI Info" android-cli-info)
   ("U" "Update Android CLI" android-cli-update)])

(provide 'android-cli)

;;; android-cli.el ends here
