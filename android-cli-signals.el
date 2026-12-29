;;; android-cli-signals.el --- Crashlytics telemetry via Android CLI -*- lexical-binding: t; -*-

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

;; Transient interface for querying Crashlytics stability telemetry via
;; `android signals' (`context', `crashes', and `heaps').

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defcustom android-cli-signals-firebase-app nil
  "Default Firebase app ID used by `android signals' commands.
Format: `1:<project_number>:android:<hash>'."
  :type '(choice (const :tag "Prompt" nil) string)
  :group 'android-cli)

(defun android-cli-signals--arg-value (prefix args)
  "Return the value of the first option in ARGS starting with PREFIX."
  (cl-some (lambda (arg)
             (when (string-prefix-p prefix arg)
               (substring arg (length prefix))))
           args))

(defun android-cli-signals--filter-args (args allowed)
  "Return options from ARGS matching ALLOWED flag names or prefixes."
  (seq-filter
   (lambda (arg)
     (cl-some (lambda (spec)
                (if (string-suffix-p "=" spec)
                    (string-prefix-p spec arg)
                  (string= spec arg)))
              allowed))
   args))

(defun android-cli-signals--resolve-app (args)
  "Return Firebase app ID from ARGS, `android-cli-signals-firebase-app', or prompt."
  (let ((app (or (android-cli-signals--arg-value "--firebase-app=" args)
                 android-cli-signals-firebase-app
                 (read-string "Firebase App ID (1:<num>:android:<hash>): "))))
    (when (string-blank-p app)
      (user-error "Firebase App ID is required"))
    app))

(defun android-cli-signals--json-p (args)
  "Return non-nil when ARGS select JSON output."
  (member "--format=json" args))

(defun android-cli-signals--command (group action args allowed &optional extra)
  "Build an `android signals GROUP ACTION' command.
ARGS are filtered against ALLOWED and combined with EXTRA."
  (let ((app (android-cli-signals--resolve-app args)))
    (apply #'android-cli-command
           (append (list "signals" group
                         (format "--firebase-app=%s" app)
                         action)
                   (android-cli-signals--filter-args args allowed)
                   extra))))

;;;###autoload
(defun android-cli-signals-context (&optional project args)
  "List accessible Crashlytics projects and apps.
Optional PROJECT filters to one Firebase project ID; ARGS supply flags."
  (interactive
   (list (read-string "Firebase project ID (optional): ")
         (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (apply #'android-cli-command
                     (append '("signals" "context")
                             (and project (not (string-empty-p project))
                                  (list (format "--firebase-project=%s" project)))
                             (android-cli-signals--filter-args args '("--format=")))))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         "*android-cli-signals-context*"
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to query Crashlytics context:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-signals-crashes-list (&optional args)
  "List Crashlytics crash, ANR, and non-fatal issues with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (android-cli-signals--command
               "crashes" "list" args
               '("--timeframe=" "--type=" "--app-version=" "--api-level="
                 "--limit=" "--sort-by=" "--format=")))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         "*android-cli-crashes*"
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to list Crashlytics issues:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-signals-crashes-describe (issue-id &optional args)
  "Describe Crashlytics ISSUE-ID with optional ARGS."
  (interactive
   (list (read-string "Crashlytics issue ID: ")
         (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (when (string-blank-p issue-id)
    (user-error "Issue ID cannot be empty"))
  (let* ((cmd (android-cli-signals--command
               "crashes" "describe" args
               '("--timeframe=" "--format=")
               (list issue-id)))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         (format "*android-cli-crash: %s*" issue-id)
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to describe Crashlytics issue %s:\n%s" issue-id (cdr result)))))

;;;###autoload
(defun android-cli-signals-crashes-samples (issue-id &optional args)
  "List sample crash events for ISSUE-ID with optional ARGS."
  (interactive
   (list (read-string "Crashlytics issue ID: ")
         (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (android-cli-signals--command
               "crashes" "samples" args
               '("--timeframe=" "--limit=" "--format=")
               (list issue-id)))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         (format "*android-cli-crash-samples: %s*" issue-id)
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to list crash samples for %s:\n%s" issue-id (cdr result)))))

;;;###autoload
(defun android-cli-signals-crashes-facets (&optional args)
  "Break down Crashlytics event counts across dimensions with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (android-cli-signals--command
               "crashes" "facets" args
               '("--timeframe=" "--format=")))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         "*android-cli-crash-facets*"
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to list crash facets:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-signals-heaps-list (&optional args)
  "List Crashlytics low-memory heap dumps with optional ARGS."
  (interactive
   (list (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (android-cli-signals--command
               "heaps" "list" args
               '("--timeframe=" "--kind=" "--app-version=" "--api-level="
                 "--limit=" "--format=")))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         "*android-cli-heaps*"
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to list Crashlytics heap dumps:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-signals-heaps-describe (heap-id &optional args)
  "Describe Crashlytics HEAP-ID with optional ARGS."
  (interactive
   (list (read-string "Heap dump ID: ")
         (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let* ((cmd (android-cli-signals--command
               "heaps" "describe" args '("--format=") (list heap-id)))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         (format "*android-cli-heap: %s*" heap-id)
         (cdr result)
         (when (android-cli-signals--json-p args)
           (android-cli-json-mode)))
      (error "Failed to describe heap dump %s:\n%s" heap-id (cdr result)))))

;;;###autoload
(defun android-cli-signals-heaps-download (heap-id output-dir &optional args)
  "Download Crashlytics HEAP-ID into OUTPUT-DIR with optional ARGS."
  (interactive
   (list (read-string "Heap dump ID: ")
         (read-directory-name "Download heap dump to directory: ")
         (when (eq transient-current-command 'android-cli-signals)
           (transient-args 'android-cli-signals))))
  (let ((cmd (android-cli-signals--command
              "heaps" "download" args
              '("--format=")
              (list (format "--output=%s" (expand-file-name output-dir))
                    heap-id))))
    (android-cli-start-comint
     cmd
     "*android-cli-heap-download*"
     "android-cli-heap-download"
     (format "Downloaded heap dump %s" heap-id)
     (format "Failed to download heap dump %s" heap-id))))

;;;###autoload (autoload 'android-cli-signals "android-cli-signals" nil t)
(transient-define-prefix android-cli-signals ()
  "Query Crashlytics crashes, ANRs, and OOM heap dumps."
  ["Options"
   ("-a" "Firebase App ID" "--firebase-app=")
   ("-t" "Timeframe" "--timeframe=" :choices ("24h" "7d" "30d" "60d" "90d"))
   ("-v" "App version" "--app-version=")
   ("-A" "API level" "--api-level=")
   ("-n" "Limit" "--limit=")
   ("-f" "Output format" "--format=" :choices ("text" "json"))]
  ["Context & Crashes"
   ("c" "List Firebase projects & apps" android-cli-signals-context)
   ("l" "List crash/ANR issues" android-cli-signals-crashes-list)
   ("d" "Describe issue" android-cli-signals-crashes-describe)
   ("s" "List issue samples" android-cli-signals-crashes-samples)
   ("F" "Breakdown facets" android-cli-signals-crashes-facets)]
  ["OOM Heap Dumps"
   ("h" "List heap dumps" android-cli-signals-heaps-list)
   ("H" "Describe heap dump" android-cli-signals-heaps-describe)
   ("w" "Download heap dump" android-cli-signals-heaps-download)])

(provide 'android-cli-signals)

;;; android-cli-signals.el ends here
