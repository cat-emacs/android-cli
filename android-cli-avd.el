;;; android-cli-avd.el --- Manage Android Virtual Devices -*- lexical-binding: t; -*-

;; Copyright (C) 2009-2018 R.W. van 't Veer
;; Copyright (C) 2025-2026 Cat Emacs

;; Author: Cat Emacs
;; Keywords: tools processes android
;; Package-Requires: ((emacs "28.1") (transient "0.3.0"))
;; URL: https://github.com/cat-emacs/android-cli

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Provides a Transient interface for creating and managing Android
;; Virtual Devices.  Supports switching between Google's `android' CLI
;; (`android emulator' / `android sdk') and legacy SDK command-line tools
;; (`avdmanager' / `sdkmanager' / `emulator').

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defcustom android-cli-avd-backend 'auto
  "Backend used to manage Android Virtual Devices and system images.
When set to `auto', prefer `android-cli' when available and fall back to
`avdmanager' and `sdkmanager'.
When set to `android-cli', always use the `android' CLI.
When set to `avdmanager', use `avdmanager', `sdkmanager', and `emulator'."
  :type '(choice (const :tag "Auto (prefer android-cli)" auto)
                 (const :tag "Android CLI (android)" android-cli)
                 (const :tag "Legacy SDK tools (avdmanager)" avdmanager))
  :group 'android-cli)

(defcustom android-cli-avd-default ""
  "Default AVD name to start when non-empty."
  :type 'string
  :group 'android-cli)

(defun android-cli-avd--effective-backend ()
  "Return the active AVD backend symbol (`android-cli' or `avdmanager')."
  (pcase android-cli-avd-backend
    ('android-cli 'android-cli)
    ('avdmanager 'avdmanager)
    (_ (if (android-cli-executable) 'android-cli 'avdmanager))))

(defun android-cli-avd--use-cli-p ()
  "Return non-nil when AVD operations should use `android-cli'."
  (eq (android-cli-avd--effective-backend) 'android-cli))

(defun android-cli-avd--run-tool (name &rest args)
  "Run fallback SDK tool NAME with ARGS and return (STATUS . OUTPUT)."
  (apply #'android-cli-run-command (android-cli-sdk-tool-path name) args))

(defun android-cli-avd--normalize-system-image (package)
  "Return canonical semicolon-separated name for system image PACKAGE."
  (if (string-prefix-p "system-images/" package)
      (string-replace "/" ";" package)
    package))

(defun android-cli-avd--cli-system-image (package)
  "Return slash-separated Android CLI name for system image PACKAGE."
  (string-replace ";" "/" package))

(defun android-cli-avd--parse-system-image-inventory (output)
  "Return installed and available system images parsed from SDK OUTPUT."
  (let ((case-fold-search t)
        section
        installed
        available)
    (dolist (line (split-string (android-cli-clean-output output) "\n" t))
      (cond
       ((string-match-p "^[[:space:]]*installed packages:" line)
        (setq section 'installed))
       ((string-match-p "^[[:space:]]*available packages:" line)
        (setq section 'available))
       ((string-match-p "^[[:space:]]*available updates:" line)
        (setq section nil))
       ((and section
             (string-match
              "^[[:space:]]*\\(system-images\\(?:;\\|/\\)[^|[:space:]]+\\)"
              line))
        (let ((package
               (android-cli-avd--normalize-system-image (match-string 1 line))))
          (if (eq section 'installed)
              (push package installed)
            (push package available))))))
    (setq installed (delete-dups (nreverse installed))
          available (delete-dups (nreverse available)))
    (list :installed installed
          :available (seq-difference available installed #'string=))))

(defun android-cli-avd--parse-device-profiles (output)
  "Return device profile ids parsed from `avdmanager' OUTPUT."
  (delete-dups
   (delq nil
         (mapcar
          (lambda (line)
            (cond
             ((string-match
               "^[[:space:]]*id:[[:space:]]*[^[:space:]]+[[:space:]]+or[[:space:]]*\"?\\([^\"]+\\)\"?"
               line)
              (match-string 1 line))
             ((string-match
               "^[[:space:]]*id:[[:space:]]*\"?\\([^\"[:space:]]+\\)\"?"
               line)
              (match-string 1 line))))
          (split-string (android-cli-clean-output output) "\n" t)))))

(defun android-cli-avd--system-image-list-result ()
  "Return the result of listing installed and available system images."
  (pcase android-cli-avd-backend
    ('android-cli
     (android-cli-run "sdk" "list" "--all" "system-images*"))
    ('avdmanager
     (android-cli-avd--run-tool "sdkmanager" "--list"))
    (_
     (or (and (android-cli-executable)
              (let ((result
                     (android-cli-run "sdk" "list" "--all" "system-images*")))
                (and (zerop (car result)) result)))
         (android-cli-avd--run-tool "sdkmanager" "--list")))))

(defun android-cli-avd--system-image-inventory ()
  "Return a plist of installed and available Android system images."
  (let* ((result (android-cli-avd--system-image-list-result))
         (status (car result)))
    (unless (zerop status)
      (error "Unable to list Android system images:\n%s" (cdr result)))
    (android-cli-avd--parse-system-image-inventory (cdr result))))

(defun android-cli-avd--device-profiles ()
  "Return Android device profile ids known to `avdmanager'."
  (let* ((result (android-cli-avd--run-tool "avdmanager" "list" "device"))
         (status (car result)))
    (when (zerop status)
      (android-cli-avd--parse-device-profiles (cdr result)))))

(defun android-cli-avd--cli-device-profiles ()
  "Return device profile names known to Android CLI."
  (let* ((result (android-cli-run "emulator" "create" "--list-profiles"))
         (status (car result)))
    (when (zerop status)
      (android-cli-parse-lines (cdr result)))))

(defun android-cli-avd-names ()
  "Return names of Android Virtual Devices installed on the local machine."
  (let* ((result (if (android-cli-avd--use-cli-p)
                     (android-cli-run "emulator" "list")
                   (android-cli-avd--run-tool "emulator" "-list-avds")))
         (status (car result))
         (avds (android-cli-parse-lines (cdr result))))
    (if (and (zerop status) avds)
        avds
      (error "No Android Virtual Devices found"))))

(defun android-cli-avd--read-name (&optional prompt)
  "Prompt for an installed AVD name with optional PROMPT."
  (completing-read (or prompt "Android Virtual Device: ")
                   (android-cli-avd-names) nil t))

(defun android-cli-avd--running-emulators ()
  "Return serial numbers of running Android emulators."
  (let* ((result (android-cli-run-adb "devices"))
         (status (car result))
         emulators)
    (when (zerop status)
      (dolist (line (split-string (cdr result) "\n" t))
        (when (string-match "^\\(emulator-[0-9]+\\)[ \t]+device$" line)
          (push (match-string 1 line) emulators))))
    (nreverse emulators)))

(defun android-cli-avd--read-running-emulator ()
  "Prompt for a running emulator serial, or return the only one."
  (let ((emulators (android-cli-avd--running-emulators)))
    (cond
     ((null emulators) (error "No Android emulators are running"))
     ((= (length emulators) 1) (car emulators))
     (t (completing-read "Running emulator: " emulators nil t)))))

(defun android-cli-avd--system-image-candidates (inventory)
  "Return completion candidates for system image INVENTORY."
  (append
   (mapcar (lambda (package)
             (cons (format "[installed] %s" package)
                   (cons package t)))
           (plist-get inventory :installed))
   (mapcar (lambda (package)
             (cons (format "[download]  %s" package)
                   (cons package nil)))
           (plist-get inventory :available))))

(defun android-cli-avd--read-system-image ()
  "Prompt for a system image and return (PACKAGE . INSTALLED-P)."
  (let* ((inventory (android-cli-avd--system-image-inventory))
         (candidates (android-cli-avd--system-image-candidates inventory)))
    (unless candidates
      (error "No Android system images are available"))
    (cdr (assoc (completing-read "System image: "
                                 (mapcar #'car candidates) nil t)
                candidates))))

(defun android-cli-avd--sdk-install-command (package)
  "Return a command list that installs system image PACKAGE."
  (if (android-cli-avd--use-cli-p)
      (android-cli-command
       "sdk" "install"
       (android-cli-avd--cli-system-image package))
    (list (android-cli-sdk-tool-path "sdkmanager") package)))

(defun android-cli-avd--cli-create-command (&optional profile)
  "Return an Android CLI command list to create an AVD for PROFILE."
  (apply #'android-cli-command
         (append '("emulator" "create")
                 (and profile
                      (not (string-empty-p profile))
                      (list profile)))))

(defun android-cli-avd--start-command (avd &optional args)
  "Return a command list to start AVD with optional transient ARGS."
  (if (android-cli-avd--use-cli-p)
      (let ((flags (seq-filter
                    (lambda (arg)
                      (member arg '("--cold" "--headless")))
                    args)))
        (apply #'android-cli-command
               (append '("emulator" "start") flags (list avd))))
    (list (android-cli-sdk-tool-path "emulator") "-avd" avd)))

(defun android-cli-avd--start-system-image-install (package callback)
  "Install system image PACKAGE asynchronously, then call CALLBACK."
  (android-cli-start-comint
   (android-cli-avd--sdk-install-command package)
   "*android-system-image-install*"
   (format "android-system-image-%s" (substring (md5 package) 0 8))
   (format "Installed Android system image %s" package)
   (format "Failed to install Android system image %s" package)
   callback))

(defun android-cli-avd--start-cli-create (&optional profile callback)
  "Create an AVD for PROFILE asynchronously via Android CLI, then call CALLBACK."
  (let ((label (if (and profile (not (string-empty-p profile)))
                   profile
                 "default")))
    (android-cli-start-comint
     (android-cli-avd--cli-create-command profile)
     "*android-avd-create*"
     "android-avd-create"
     (format "Created Android Virtual Device (%s)" label)
     (format "Failed to create Android Virtual Device (%s)" label)
     callback)))

(defun android-cli-avd--confirm-system-image-install (package callback)
  "Confirm installation of system image PACKAGE, then call CALLBACK."
  (when (yes-or-no-p (format "Download system image %s? " package))
    (android-cli-avd--start-system-image-install package callback)))

(defun android-cli-avd--create-device (name package device)
  "Create AVD NAME using system image PACKAGE and hardware DEVICE."
  (let* ((args (append '("create" "avd" "--name")
                       (list name "--package" package "--force")
                       (and (not (string-empty-p device))
                            (list "--device" device))))
         (result
          (apply #'android-cli-run-with-input
                 "no\n" (android-cli-sdk-tool-path "avdmanager") args))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (progn
          (android-cli--log "created Android Virtual Device %s" name)
          (message "%s" (string-trim output)))
      (error "Unable to create AVD %s:\n%s" name output))))

;;;###autoload
(defun android-cli-avd-select-backend (backend)
  "Switch `android-cli-avd-backend' to BACKEND."
  (interactive
   (list (intern
          (completing-read
           (format "AVD backend (current %s): " android-cli-avd-backend)
           '("auto" "android-cli" "avdmanager")
           nil t))))
  (unless (memq backend '(auto android-cli avdmanager))
    (user-error "Unsupported AVD backend: %s" backend))
  (setq android-cli-avd-backend backend)
  (message "Android AVD backend set to %s (active: %s)"
           android-cli-avd-backend (android-cli-avd--effective-backend)))

;;;###autoload
(defun android-cli-avd-install-system-image (&optional package callback)
  "Download and install system image PACKAGE, then call CALLBACK.
Interactively, prompt for an image that is not installed."
  (interactive)
  (let* ((inventory (android-cli-avd--system-image-inventory))
         (installed (plist-get inventory :installed))
         (available (plist-get inventory :available))
         (package
          (or package
              (and available
                   (completing-read "Download system image: "
                                    available nil t)))))
    (unless package
      (user-error "No downloadable Android system images found"))
    (if (member package installed)
        (progn
          (message "Android system image is already installed: %s" package)
          (when callback
            (funcall callback)))
      (unless (member package available)
        (user-error "Android system image is not available: %s" package))
      (android-cli-avd--confirm-system-image-install package callback))))

;;;###autoload
(defun android-cli-avd-start (&optional args)
  "Launch an Android emulator with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-avd)
           (transient-args 'android-cli-avd))))
  (let* ((avd (or (and (not (string-blank-p android-cli-avd-default))
                       android-cli-avd-default)
                  (android-cli-avd--read-name)))
         (command (android-cli-avd--start-command avd args)))
    (android-cli--log "starting emulator %s" avd)
    (unless (apply #'android-cli-start-exclusive
                   (format "*android-emulator-%s*" avd)
                   (car command)
                   (cdr command))
      (android-cli--log "emulator for %s is already running or being started" avd))))

;;;###autoload
(defun android-cli-avd-list ()
  "List configured Android Virtual Devices in a help buffer."
  (interactive)
  (let* ((result (if (android-cli-avd--use-cli-p)
                     (android-cli-run "emulator" "list" "--long")
                   (android-cli-avd--run-tool "avdmanager" "list" "avd")))
         (status (car result))
         (output (android-cli-clean-output (cdr result))))
    (if (zerop status)
        (android-cli-display-output
         "*android-avds*"
         (if (string-blank-p output)
             "No Android Virtual Devices found.\n"
           output))
      (error "Unable to list Android Virtual Devices:\n%s" output))))

;;;###autoload
(defun android-cli-avd-create ()
  "Create an Android Virtual Device, downloading its system image if needed."
  (interactive)
  (if (android-cli-avd--use-cli-p)
      (let* ((profiles (android-cli-avd--cli-device-profiles))
             (default (if (member "medium_phone" profiles)
                          "medium_phone"
                        (car profiles)))
             (profile
              (completing-read
               (if default
                   (format "Device profile (default %s): " default)
                 "Device profile (optional): ")
               profiles nil (and profiles t) nil nil default)))
        (android-cli-avd--start-cli-create profile))
    (let ((name (read-string "New AVD name: ")))
      (when (string-empty-p name)
        (user-error "AVD name cannot be empty"))
      (let* ((image (android-cli-avd--read-system-image))
             (package (car image))
             (installed (cdr image))
             (devices (android-cli-avd--device-profiles))
             (device (and devices
                          (completing-read "Device profile (optional): "
                                           devices nil nil))))
        (if installed
            (android-cli-avd--create-device name package device)
          (android-cli-avd--confirm-system-image-install
           package
           (lambda ()
             (android-cli-avd--create-device name package device))))))))

;;;###autoload
(defun android-cli-avd-delete (&optional force)
  "Delete an Android Virtual Device.
With prefix argument FORCE, pass `--force' when using `android-cli'."
  (interactive "P")
  (let ((name (android-cli-avd--read-name "Delete Android Virtual Device: ")))
    (when (yes-or-no-p (format "Delete AVD %s? " name))
      (let* ((result
              (if (android-cli-avd--use-cli-p)
                  (apply #'android-cli-run
                         (append '("emulator" "remove")
                                 (and force '("--force"))
                                 (list name)))
                (android-cli-avd--run-tool
                 "avdmanager" "delete" "avd" "--name" name)))
             (status (car result)))
        (if (zerop status)
            (message "Deleted AVD %s" name)
          (error "Unable to delete AVD %s:\n%s" name (cdr result)))))))

;;;###autoload
(defun android-cli-avd-stop ()
  "Stop a running Android emulator."
  (interactive)
  (let* ((emulator (android-cli-avd--read-running-emulator))
         (result (if (android-cli-avd--use-cli-p)
                     (android-cli-run "emulator" "stop" emulator)
                   (android-cli-run-adb "-s" emulator "emu" "kill")))
         (status (car result)))
    (if (zerop status)
        (message "Stopped Android emulator %s" emulator)
      (error "Unable to stop Android emulator %s:\n%s"
             emulator (cdr result)))))

;;;###autoload
(defun android-cli-avd-wipe-data ()
  "Start an AVD with its user data wiped."
  (interactive)
  (let ((avd (android-cli-avd--read-name "Wipe data and start AVD: ")))
    (when (yes-or-no-p (format "Wipe all data for AVD %s and start it? " avd))
      (android-cli--log "wiping data for AVD %s" avd)
      (unless (android-cli-start-exclusive
               (format "*android-emulator-%s*" avd)
               (android-cli-sdk-tool-path "emulator")
               "-avd" avd "-wipe-data")
        (android-cli--log "emulator for %s is already running or being started" avd)))))

(defun android-cli-avd--backend-description ()
  "Return a Transient label describing the configured and active AVD backend."
  (format "Backend (%s -> %s)"
          android-cli-avd-backend
          (android-cli-avd--effective-backend)))

;;;###autoload (autoload 'android-cli-avd "android-cli-avd" nil t)
(transient-define-prefix android-cli-avd ()
  "Create and manage Android Virtual Devices."
  ["Options"
   ("-c" "Cold boot (android-cli)" "--cold")
   ("-H" "Headless (android-cli)" "--headless")
   ("b" android-cli-avd-select-backend
    :description android-cli-avd--backend-description
    :transient t)]
  ["AVD"
   ("l" "List AVDs" android-cli-avd-list)
   ("c" "Create AVD" android-cli-avd-create)
   ("i" "Install system image" android-cli-avd-install-system-image)
   ("d" "Delete AVD" android-cli-avd-delete)
   ("w" "Wipe data and start" android-cli-avd-wipe-data)]
  ["Emulator"
   ("s" "Start emulator" android-cli-avd-start)
   ("k" "Stop emulator" android-cli-avd-stop)])

(provide 'android-cli-avd)

;;; android-cli-avd.el ends here
