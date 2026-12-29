;;; android-cli-profiler.el --- Android CLI profiler interface -*- lexical-binding: t; -*-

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

;; Transient interface for `android profiler': Perfetto system traces,
;; JVM heap dumps, LeakCanary monitoring, and profiling session control.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defun android-cli-profiler--filter-args (args allowed)
  "Keep options from ARGS matching ALLOWED flag names or prefixes."
  (seq-filter
   (lambda (arg)
     (cl-some (lambda (spec)
                (if (string-suffix-p "=" spec)
                    (string-prefix-p spec arg)
                  (string= spec arg)))
              allowed))
   args))

(defun android-cli-profiler--command (group action args allowed &optional extra)
  "Build an `android profiler GROUP ACTION' command.
ARGS are filtered against ALLOWED and appended with EXTRA."
  (apply #'android-cli-command
         (append (list "profiler" group action)
                 (android-cli-profiler--filter-args args allowed)
                 extra)))

;;; System trace

;;;###autoload
(defun android-cli-profiler-systemtrace-prepare (&optional args)
  "Prepare device and app for Perfetto system tracing with ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let* ((cmd (android-cli-profiler--command
               "systemtrace" "prepare" args
               '("--device=" "--package=" "--activity=" "--preset="
                 "--enable=" "--disable=" "--launch" "--session=")))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-profiler*" (cdr result))
      (error "System trace prepare failed:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-profiler-systemtrace-start (&optional args)
  "Start a Perfetto system trace recording with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let ((cmd (android-cli-profiler--command
              "systemtrace" "start" args
              '("--device=" "--package=" "--activity=" "--preset="
                "--enable=" "--disable=" "--duration=" "--output="
                "--launch" "--keep-session" "--session=" "--wait"))))
    (android-cli-start-comint
     cmd
     "*android-cli-systemtrace*"
     "android-cli-systemtrace"
     "System trace command finished"
     "System trace failed")))

;;;###autoload
(defun android-cli-profiler-systemtrace-stop (&optional args)
  "Stop Perfetto system trace recording and pull artifact with ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let ((cmd (android-cli-profiler--command
              "systemtrace" "stop" args
              '("--device=" "--session=" "--keep-session"))))
    (android-cli-start-comint
     cmd
     "*android-cli-systemtrace-stop*"
     "android-cli-systemtrace-stop"
     "Stopped system trace and pulled artifact"
     "Failed to stop system trace")))

;;; Heap dump

;;;###autoload
(defun android-cli-profiler-heapdump (&optional process args)
  "Capture a JVM heap dump for PROCESS with optional ARGS."
  (interactive
   (let ((default (android-cli-default-package))
         (targs (when (eq transient-current-command 'android-cli-profiler)
                  (transient-args 'android-cli-profiler))))
     (list (read-string
            (if default
                (format "Process name (default %s): " default)
              "Process name (optional): ")
            nil nil default)
           targs)))
  (let* ((extra (and process (not (string-empty-p process))
                     (list (format "--process=%s" process))))
         (cmd (android-cli-profiler--command
               "heapdump" "capture" args
               '("--device=" "--type=" "--gc" "--output=" "--session=" "--timeout=")
               extra)))
    (android-cli-start-comint
     cmd
     "*android-cli-heapdump*"
     "android-cli-heapdump"
     "Captured JVM heap dump"
     "Failed to capture JVM heap dump")))

;;; LeakCanary

;;;###autoload
(defun android-cli-profiler-leakcanary-start (&optional package args)
  "Start LeakCanary monitoring for PACKAGE with optional ARGS."
  (interactive
   (let ((default (android-cli-default-package))
         (targs (when (eq transient-current-command 'android-cli-profiler)
                  (transient-args 'android-cli-profiler))))
     (list (read-string
            (if default
                (format "Package name (default %s): " default)
              "Package name (optional): ")
            nil nil default)
           targs)))
  (let* ((extra (and package (not (string-empty-p package))
                     (list (format "--package=%s" package))))
         (cmd (android-cli-profiler--command
               "leakcanary" "start" args
               '("--device=" "--output=" "--session=" "--no-auto-dump")
               extra)))
    (android-cli-start-comint
     cmd
     "*android-cli-leakcanary*"
     "android-cli-leakcanary"
     "Started LeakCanary session"
     "Failed to start LeakCanary session")))

;;;###autoload
(defun android-cli-profiler-leakcanary-dump (&optional args)
  "Trigger an immediate LeakCanary heap dump with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let ((cmd (android-cli-profiler--command
              "leakcanary" "dump" args '("--device=" "--session="))))
    (android-cli-start-comint
     cmd
     "*android-cli-leakcanary-dump*"
     "android-cli-leakcanary-dump"
     "LeakCanary dump completed"
     "LeakCanary dump failed")))

;;;###autoload
(defun android-cli-profiler-leakcanary-stop (&optional args)
  "Stop LeakCanary monitoring and print leak report with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let ((cmd (android-cli-profiler--command
              "leakcanary" "stop" args '("--device=" "--session="))))
    (android-cli-start-comint
     cmd
     "*android-cli-leakcanary-stop*"
     "android-cli-leakcanary-stop"
     "Stopped LeakCanary session"
     "Failed to stop LeakCanary session")))

;;; Sessions

;;;###autoload
(defun android-cli-profiler-session-list (&optional all)
  "List active profiling sessions.
With prefix argument ALL, include terminated and failed sessions."
  (interactive "P")
  (let* ((cmd (apply #'android-cli-command
                     (append '("profiler" "session" "list")
                             (and all '("--all")))))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-profiler-sessions*" (cdr result))
      (error "Failed to list profiling sessions:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-profiler-session-status (&optional args)
  "Show profiling session status with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (let* ((cmd (android-cli-profiler--command
               "session" "status" args '("--device=" "--session=")))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-profiler-status*" (cdr result))
      (error "Failed to query profiling session status:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-profiler-session-terminate (&optional args)
  "Terminate a profiling session and restore device state with ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-profiler)
           (transient-args 'android-cli-profiler))))
  (when (yes-or-no-p "Terminate profiling session? ")
    (let* ((cmd (android-cli-profiler--command
                 "session" "terminate" args '("--device=" "--session=")))
           (result (apply #'android-cli-run-command cmd)))
      (if (zerop (car result))
          (message "Terminated profiling session")
        (error "Failed to terminate profiling session:\n%s" (cdr result))))))

;;;###autoload (autoload 'android-cli-profiler "android-cli-profiler" nil t)
(transient-define-prefix android-cli-profiler ()
  "Profile Android apps and devices via `android profiler'."
  ["Common Options"
   ("-d" "Device serial or AVD" "--device=")
   ("-p" "Package name" "--package=")
   ("-S" "Session ID" "--session=")
   ("-o" "Output path" "--output=")]
  ["Trace & Heap Options"
   ("-P" "Trace preset" "--preset=")
   ("-t" "Duration (systemtrace)" "--duration=")
   ("-l" "Launch app (systemtrace)" "--launch")
   ("-k" "Keep session active" "--keep-session")
   ("-T" "Heap dump type" "--type=" :choices ("hprof" "perfetto"))
   ("-g" "Trigger GC before hprof" "--gc")
   ("-n" "No auto dump (LeakCanary)" "--no-auto-dump")]
  ["System Trace"
   ("p" "Prepare trace" android-cli-profiler-systemtrace-prepare)
   ("s" "Start trace" android-cli-profiler-systemtrace-start)
   ("x" "Stop trace & pull" android-cli-profiler-systemtrace-stop)]
  ["Memory & Sessions"
   ("h" "Capture heap dump" android-cli-profiler-heapdump)
   ("L" "LeakCanary start" android-cli-profiler-leakcanary-start)
   ("D" "LeakCanary dump" android-cli-profiler-leakcanary-dump)
   ("K" "LeakCanary stop" android-cli-profiler-leakcanary-stop)
   ("l" "List sessions" android-cli-profiler-session-list)
   ("?" "Session status" android-cli-profiler-session-status)
   ("X" "Terminate session" android-cli-profiler-session-terminate)])

(provide 'android-cli-profiler)

;;; android-cli-profiler.el ends here
