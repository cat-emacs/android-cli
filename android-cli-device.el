;;; android-cli-device.el --- Device Hub, remote devices, screen, layout, input -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cat Emacs

;; Author: Cat Emacs
;; Keywords: tools processes android
;; Package-Requires: ((emacs "28.1") (transient "0.3.0"))
;; URL: https://github.com/cat-emacs/android-cli

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Transient interfaces for `android device' (`hub' and `remote'),
;; `android screen' (`capture' and `resolve'), `android layout', and
;; `android input' (`tap', `swipe', `scroll', `text', and `key').

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defcustom android-cli-device-screenshot-directory temporary-file-directory
  "Default directory used when saving captured device screenshots."
  :type 'directory
  :group 'android-cli)

(defcustom android-cli-remote-project nil
  "Default Google Cloud project ID for `android device remote'."
  :type '(choice (const :tag "Default" nil) string)
  :group 'android-cli)

(defun android-cli-device--arg-value (prefix args)
  "Return the value of the first option in ARGS starting with PREFIX."
  (cl-some (lambda (arg)
             (when (string-prefix-p prefix arg)
               (substring arg (length prefix))))
           args))

(defun android-cli-device--option-args (args allowed-prefixes)
  "Filter ARGS keeping flags matching ALLOWED-PREFIXES."
  (seq-filter
   (lambda (arg)
     (cl-some (lambda (prefix)
                (if (string-suffix-p "=" prefix)
                    (string-prefix-p prefix arg)
                  (string= prefix arg)))
              allowed-prefixes))
   args))

;;; Device Hub

(defun android-cli-device--hub-command (&optional args)
  "Build an `android device hub' command from Transient ARGS."
  (apply #'android-cli-command
         (append '("device" "hub")
                 (android-cli-device--option-args
                  args '("--device=" "--codec=")))))

;;;###autoload
(defun android-cli-device-hub (&optional args)
  "Launch `android device hub' desktop screen mirroring with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-device)
           (transient-args 'android-cli-device))))
  (let* ((cmd (android-cli-device--hub-command args))
         (device (or (android-cli-device--arg-value "--device=" args) "default"))
         (proc-name (format "*android-device-hub-%s*" device)))
    (if (apply #'android-cli-start-exclusive proc-name (car cmd) (cdr cmd))
        (android-cli--log "started Device Hub (%s)" device)
      (android-cli--log "Device Hub (%s) is already running" device))))

;;; Screen capture & resolve

(defun android-cli-screen--capture-command (output-file &optional args)
  "Build an `android screen capture' command saving to OUTPUT-FILE with ARGS."
  (apply #'android-cli-command
         (append '("screen" "capture")
                 (android-cli-device--option-args
                  args '("--device=" "--annotate" "--display-id="))
                 (list (format "--output=%s" (expand-file-name output-file))))))

;;;###autoload
(defun android-cli-screen-capture (&optional output-file args)
  "Capture device screen to OUTPUT-FILE with optional ARGS and open it."
  (interactive
   (let ((targs (when (eq transient-current-command 'android-cli-device)
                  (transient-args 'android-cli-device)))
         (default-file
          (expand-file-name
           (format "android-screen-%s.png"
                   (format-time-string "%Y%m%d-%H%M%S"))
           android-cli-device-screenshot-directory)))
     (list (read-file-name "Save screenshot to: "
                           (file-name-directory default-file)
                           default-file nil
                           (file-name-nondirectory default-file))
           targs)))
  (let* ((file (expand-file-name output-file))
         (cmd (android-cli-screen--capture-command file args))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (progn
          (message "Saved screenshot to %s" file)
          (when (file-exists-p file)
            (find-file-other-window file)))
      (error "Screen capture failed:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-screen-resolve (screenshot template)
  "Resolve annotated labels in TEMPLATE against SCREENSHOT."
  (interactive
   (list (read-file-name "Annotated screenshot PNG: "
                         android-cli-device-screenshot-directory nil t)
         (read-string "String with #N placeholders: ")))
  (let* ((result (android-cli-run
                  "screen" "resolve"
                  (format "--screenshot=%s" (expand-file-name screenshot))
                  (format "--string=%s" template)))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output "*android-cli-screen-resolve*" output)
      (error "Screen resolve failed:\n%s" output))))

;;; Layout inspection

(defun android-cli-layout--command (&optional args)
  "Build an `android layout' command from Transient ARGS."
  (apply #'android-cli-command
         (append '("layout" "--pretty")
                 (android-cli-device--option-args
                  args '("--device=" "--flat" "--full" "--no-idle")))))

;;;###autoload
(defun android-cli-layout (&optional args)
  "Inspect the current device UI layout tree with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-device)
           (transient-args 'android-cli-device))))
  (let* ((cmd (android-cli-layout--command args))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         "*android-cli-layout*" (cdr result) (android-cli-json-mode))
      (error "Failed to inspect layout:\n%s" (cdr result)))))

;;; UI Input

(defun android-cli-input--command (subcommand args &rest extra)
  "Build an `android input SUBCOMMAND' command with Transient ARGS and EXTRA."
  (apply #'android-cli-command
         (append '("input")
                 (android-cli-device--option-args args '("--device="))
                 (list subcommand)
                 extra)))

(defun android-cli-input--run (subcommand args &rest extra)
  "Execute `android input SUBCOMMAND' with ARGS and EXTRA."
  (let* ((cmd (apply #'android-cli-input--command subcommand args extra))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (message "Android input %s succeeded" subcommand)
      (error "Android input %s failed:\n%s" subcommand (cdr result)))))

;;;###autoload
(defun android-cli-input-tap (target &optional args)
  "Tap on UI element matching TARGET selector with optional ARGS."
  (interactive
   (list (read-string "Tap selector (e.g. text=Submit or x,y): ")
         (when (eq transient-current-command 'android-cli-input)
           (transient-args 'android-cli-input))))
  (android-cli-input--run "tap" args target))

;;;###autoload
(defun android-cli-input-text (target text &optional args)
  "Type TEXT into UI element matching TARGET with optional ARGS."
  (interactive
   (list (read-string "Target selector: ")
         (read-string "Text to type: ")
         (when (eq transient-current-command 'android-cli-input)
           (transient-args 'android-cli-input))))
  (android-cli-input--run "text" args target text))

;;;###autoload
(defun android-cli-input-key (key &optional args)
  "Press Android hardware or navigation KEY with optional ARGS."
  (interactive
   (list (completing-read
          "Key: "
          '("back" "home" "recents" "enter" "power" "volume-up" "volume-down")
          nil nil)
         (when (eq transient-current-command 'android-cli-input)
           (transient-args 'android-cli-input))))
  (android-cli-input--run "key" args key))

;;;###autoload
(defun android-cli-input-swipe (target direction &optional distance args)
  "Swipe TARGET in DIRECTION by optional DISTANCE with ARGS."
  (interactive
   (list (read-string "Target selector: ")
         (completing-read "Direction: " '("up" "down" "left" "right") nil t)
         (read-string "Distance (0.0-1.0, optional): ")
         (when (eq transient-current-command 'android-cli-input)
           (transient-args 'android-cli-input))))
  (apply #'android-cli-input--run
         "swipe" args
         (append (list (format "--dir=%s" direction))
                 (and distance (not (string-empty-p distance))
                      (list (format "--distance=%s" distance)))
                 (list target))))

;;;###autoload
(defun android-cli-input-scroll (target direction &optional until args)
  "Scroll container TARGET in DIRECTION, optionally until UNTIL, with ARGS."
  (interactive
   (list (read-string "Container selector: ")
         (completing-read "Direction: " '("up" "down" "left" "right") nil t)
         (read-string "Scroll until selector (optional): ")
         (when (eq transient-current-command 'android-cli-input)
           (transient-args 'android-cli-input))))
  (apply #'android-cli-input--run
         "scroll" args
         (append (list (format "--dir=%s" direction))
                 (and until (not (string-empty-p until))
                      (list (format "--until=%s" until)))
                 (list target))))

;;;###autoload (autoload 'android-cli-input "android-cli-device" nil t)
(transient-define-prefix android-cli-input ()
  "Interact with UI elements on a connected Android device."
  ["Options"
   ("-d" "Device serial" "--device=")]
  ["Actions"
   ("t" "Tap element" android-cli-input-tap)
   ("i" "Type text" android-cli-input-text)
   ("k" "Press key" android-cli-input-key)
   ("w" "Swipe" android-cli-input-swipe)
   ("s" "Scroll" android-cli-input-scroll)])

;;; Remote physical devices

(defun android-cli-remote--command (subcommand args &rest extra)
  "Build an `android device remote SUBCOMMAND' command from ARGS and EXTRA."
  (let* ((project (or (android-cli-device--arg-value "--project=" args)
                      android-cli-remote-project)))
    (apply #'android-cli-command
           (append '("device" "remote")
                   (and project (not (string-empty-p project))
                        (list (format "--project=%s" project)))
                   (list subcommand)
                   extra))))

(defun android-cli-remote--read-reservation (&optional args)
  "Prompt for a remote device reservation ID using optional ARGS."
  (let* ((cmd (android-cli-remote--command "list" args "--short"))
         (result (ignore-errors (apply #'android-cli-run-command cmd)))
         (ids (when (and result (zerop (car result)))
                (android-cli-parse-lines (cdr result)))))
    (completing-read "Reservation ID: " ids nil nil)))

;;;###autoload
(defun android-cli-remote-projects (&optional all args)
  "List Google Cloud projects available for remote device streaming.
With prefix argument ALL, include projects not yet ready.  ARGS are
optional Transient options."
  (interactive
   (list current-prefix-arg
         (when (eq transient-current-command 'android-cli-device-remote)
           (transient-args 'android-cli-device-remote))))
  (let* ((cmd (apply #'android-cli-remote--command
                     "projects" args (and all '("--all"))))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-remote-projects*" (cdr result))
      (error "Failed to list remote projects:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-remote-models (&optional args)
  "List available remote physical device models with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-device-remote)
           (transient-args 'android-cli-device-remote))))
  (let* ((cmd (android-cli-remote--command "models" args))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-remote-models*" (cdr result))
      (error "Failed to list remote device models:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-remote-list (&optional all args)
  "List remote physical device reservations.
With prefix argument ALL, include inactive reservations.  ARGS are
optional Transient options."
  (interactive
   (list current-prefix-arg
         (when (eq transient-current-command 'android-cli-device-remote)
           (transient-args 'android-cli-device-remote))))
  (let* ((cmd (apply #'android-cli-remote--command
                     "list" args (and all '("--all"))))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-remote-devices*" (cdr result))
      (error "Failed to list remote reservations:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-remote-create (device-spec &optional args)
  "Create a remote reservation for DEVICE-SPEC (`codename/api') with ARGS."
  (interactive
   (list (read-string "Remote device spec (codename/api, blank for default): ")
         (when (eq transient-current-command 'android-cli-device-remote)
           (transient-args 'android-cli-device-remote))))
  (let* ((extra (append (android-cli-device--option-args args '("--connect"))
                        (and device-spec (not (string-empty-p device-spec))
                             (list device-spec))))
         (cmd (apply #'android-cli-remote--command "create" args extra)))
    (android-cli-start-comint
     cmd
     "*android-cli-remote-create*"
     "android-cli-remote-create"
     "Created remote device reservation"
     "Failed to create remote device reservation")))

;;;###autoload
(defun android-cli-remote-connect (reservation-id &optional args)
  "Connect to remote RESERVATION-ID with optional ARGS."
  (interactive
   (let ((targs (when (eq transient-current-command 'android-cli-device-remote)
                  (transient-args 'android-cli-device-remote))))
     (list (android-cli-remote--read-reservation targs) targs)))
  (let ((cmd (android-cli-remote--command "connect" args reservation-id)))
    (android-cli-start-comint
     cmd
     "*android-cli-remote-connect*"
     "android-cli-remote-connect"
     (format "Connected to remote reservation %s" reservation-id)
     (format "Failed to connect to remote reservation %s" reservation-id))))

;;;###autoload
(defun android-cli-remote-disconnect (reservation-id &optional args)
  "Disconnect from remote RESERVATION-ID with optional ARGS."
  (interactive
   (let ((targs (when (eq transient-current-command 'android-cli-device-remote)
                  (transient-args 'android-cli-device-remote))))
     (list (android-cli-remote--read-reservation targs) targs)))
  (let* ((cmd (android-cli-remote--command "disconnect" args reservation-id))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (message "Disconnected remote reservation %s" reservation-id)
      (error "Failed to disconnect %s:\n%s" reservation-id (cdr result)))))

;;;###autoload
(defun android-cli-remote-extend (reservation-id minutes &optional args)
  "Extend remote RESERVATION-ID by MINUTES with optional ARGS."
  (interactive
   (let ((targs (when (eq transient-current-command 'android-cli-device-remote)
                  (transient-args 'android-cli-device-remote))))
     (list (android-cli-remote--read-reservation targs)
           (read-string "Extend duration (minutes): " "30")
           targs)))
  (let* ((cmd (android-cli-remote--command
               "extend" args (format "--duration=%s" minutes) reservation-id))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (message "Extended reservation %s by %s minutes" reservation-id minutes)
      (error "Failed to extend %s:\n%s" reservation-id (cdr result)))))

;;;###autoload
(defun android-cli-remote-remove (reservation-id &optional args)
  "Remove remote RESERVATION-ID with optional ARGS."
  (interactive
   (let ((targs (when (eq transient-current-command 'android-cli-device-remote)
                  (transient-args 'android-cli-device-remote))))
     (list (android-cli-remote--read-reservation targs) targs)))
  (when (yes-or-no-p (format "Remove remote reservation %s? " reservation-id))
    (let* ((cmd (android-cli-remote--command "remove" args reservation-id))
           (result (apply #'android-cli-run-command cmd)))
      (if (zerop (car result))
          (message "Removed remote reservation %s" reservation-id)
        (error "Failed to remove %s:\n%s" reservation-id (cdr result))))))

;;;###autoload (autoload 'android-cli-device-remote "android-cli-device" nil t)
(transient-define-prefix android-cli-device-remote ()
  "Manage Google Cloud remote physical Android devices."
  ["Options"
   ("-p" "GCP project ID" "--project=")
   ("-c" "Connect after create" "--connect")]
  ["Discovery"
   ("P" "List GCP projects" android-cli-remote-projects)
   ("m" "List device models" android-cli-remote-models)
   ("l" "List reservations" android-cli-remote-list)]
  ["Reservations"
   ("r" "Create reservation" android-cli-remote-create)
   ("c" "Connect" android-cli-remote-connect)
   ("d" "Disconnect" android-cli-remote-disconnect)
   ("e" "Extend duration" android-cli-remote-extend)
   ("x" "Remove reservation" android-cli-remote-remove)])

;;;###autoload (autoload 'android-cli-device "android-cli-device" nil t)
(transient-define-prefix android-cli-device ()
  "Manage Android devices, screenshots, layout trees, and UI input."
  ["Device & Mirroring Options"
   ("-d" "Device serial or AVD" "--device=")
   ("-c" "Hub video codec" "--codec="
    :choices ("avc" "h264" "hevc" "vp8" "vp9" "av01"))]
  ["Screen & Layout Options"
   ("-a" "Annotate UI bounds (screen)" "--annotate")
   ("-D" "Display ID (screen)" "--display-id=")
   ("-f" "Flat layout list" "--flat")
   ("-F" "Full layout tree" "--full")
   ("-I" "Skip idle wait (layout)" "--no-idle")]
  ["Actions"
   ("h" "Launch Device Hub mirror" android-cli-device-hub)
   ("r" "Remote physical devices..." android-cli-device-remote)
   ("s" "Capture screenshot" android-cli-screen-capture)
   ("R" "Resolve annotated coords" android-cli-screen-resolve)
   ("l" "Inspect layout tree" android-cli-layout)
   ("i" "UI input menu..." android-cli-input)])

(provide 'android-cli-device)

;;; android-cli-device.el ends here
