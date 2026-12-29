;;; android-cli-analyze.el --- Analyze APK, AAB, AAR, and JAR artifacts -*- lexical-binding: t; -*-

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

;; Transient interface for inspecting Android build artifacts (APK, AAB,
;; AAR, JAR) using `android analyze'.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defun android-cli-analyze--command (path &optional args)
  "Build an `android analyze' command for artifact PATH and Transient ARGS."
  (apply #'android-cli-command
         (append '("analyze")
                 args
                 (list (expand-file-name path)))))

(defun android-cli-analyze--json-p (args)
  "Return non-nil when ARGS request JSON output."
  (cl-some (lambda (arg)
             (or (string= arg "--format=json")
                 (string= arg "-f=json")))
           args))

(defun android-cli-analyze--read-artifact ()
  "Read an APK, AAB, AAR, or JAR file path from the user."
  (let* ((root (android-cli-project-root))
         (initial-dir (or root default-directory)))
    (read-file-name
     "Artifact to analyze (APK/AAB/AAR/JAR): "
     initial-dir nil t nil
     (lambda (file)
       (or (file-directory-p file)
           (string-match-p "\\.\\(?:apk\\|aab\\|aar\\|jar\\)\\'" file))))))

;;;###autoload
(defun android-cli-analyze-file (path &optional args)
  "Analyze Android artifact PATH with optional Transient ARGS."
  (interactive
   (list (android-cli-analyze--read-artifact)
         (when (eq transient-current-command 'android-cli-analyze)
           (transient-args 'android-cli-analyze))))
  (let* ((cmd (android-cli-analyze--command path args))
         (result (apply #'android-cli-run-command cmd))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output
         (format "*android-cli-analyze: %s*" (file-name-nondirectory path))
         output
         (when (android-cli-analyze--json-p args)
           (android-cli-json-mode)))
      (error "Failed to analyze %s:\n%s" path output))))

;;;###autoload (autoload 'android-cli-analyze "android-cli-analyze" nil t)
(transient-define-prefix android-cli-analyze ()
  "Analyze an Android APK, AAB, AAR, or JAR file."
  ["Options"
   ("-a" "Analysis categories (basic,permissions,optimization)" "--analysis=")
   ("-f" "Output format" "--format="
    :choices ("json" "textproto"))]
  ["Actions"
   ("a" "Analyze artifact" android-cli-analyze-file)])

(provide 'android-cli-analyze)

;;; android-cli-analyze.el ends here
