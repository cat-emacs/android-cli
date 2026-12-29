;;; android-cli-studio.el --- Bridge to running Android Studio instances -*- lexical-binding: t; -*-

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

;; Transient interface for `android studio': check running Android Studio
;; instances, open or analyze files, find declarations and usages, and
;; look up latest Maven/Android/SDK versions.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'thingatpt)
(require 'transient)
(require 'android-cli)

(defun android-cli-studio--filter-args (args allowed)
  "Keep options in ARGS matching ALLOWED flag names or prefixes."
  (seq-filter
   (lambda (arg)
     (cl-some (lambda (spec)
                (if (string-suffix-p "=" spec)
                    (string-prefix-p spec arg)
                  (string= spec arg)))
              allowed))
   args))

(defun android-cli-studio--command (subcommand args &optional extra)
  "Build an `android studio SUBCOMMAND' command from ARGS and EXTRA."
  (apply #'android-cli-command
         (append (list "studio" subcommand)
                 (android-cli-studio--filter-args
                  args '("--pid=" "--project=" "--short"))
                 extra)))

(defun android-cli-studio--read-file (prompt)
  "Return current buffer file or read a file path with PROMPT."
  (or buffer-file-name
      (read-file-name prompt nil nil t)))

;;;###autoload
(defun android-cli-studio-check ()
  "Check running Android Studio instances."
  (interactive)
  (let* ((result (android-cli-run "studio" "check"))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output "*android-cli-studio*" output)
      (error "Android Studio check failed:\n%s" output))))

;;;###autoload
(defun android-cli-studio-open-file (&optional file args)
  "Open FILE (default current buffer file) in Android Studio with ARGS."
  (interactive
   (list (android-cli-studio--read-file "Open file in Android Studio: ")
         (when (eq transient-current-command 'android-cli-studio)
           (transient-args 'android-cli-studio))))
  (let* ((path (expand-file-name (or file (android-cli-studio--read-file "File: "))))
         (cmd (android-cli-studio--command
               "open-file"
               (android-cli-studio--filter-args args '("--pid=" "--project="))
               (list path)))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (message "Opened %s in Android Studio" (file-name-nondirectory path))
      (error "Failed to open %s in Android Studio:\n%s" path (cdr result)))))

;;;###autoload
(defun android-cli-studio-analyze-file (&optional file args)
  "Analyze FILE in Android Studio with optional ARGS."
  (interactive
   (list (android-cli-studio--read-file "Analyze file in Android Studio: ")
         (when (eq transient-current-command 'android-cli-studio)
           (transient-args 'android-cli-studio))))
  (let* ((path (expand-file-name (or file (android-cli-studio--read-file "File: "))))
         (cmd (android-cli-studio--command
               "analyze-file"
               (android-cli-studio--filter-args args '("--pid=" "--project="))
               (list path)))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output
         (format "*android-cli-studio-analyze: %s*" (file-name-nondirectory path))
         (cdr result))
      (error "Android Studio analyze-file failed:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-studio-find-declaration (symbol &optional context-file args)
  "Find declaration of SYMBOL via Android Studio.
CONTEXT-FILE defaults to variable `buffer-file-name'; ARGS supply flags."
  (interactive
   (let ((default (thing-at-point 'symbol t)))
     (list (read-string
            (if default
                (format "Find declaration (default %s): " default)
              "Find declaration for symbol: ")
            nil nil default)
           buffer-file-name
           (when (eq transient-current-command 'android-cli-studio)
             (transient-args 'android-cli-studio)))))
  (when (string-blank-p symbol)
    (user-error "Symbol cannot be empty"))
  (let* ((extra (append (and context-file
                             (list (format "--context-file=%s"
                                           (expand-file-name context-file))))
                        (list symbol)))
         (cmd (android-cli-studio--command "find-declaration" args extra))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-studio-declaration*" (cdr result))
      (error "Android Studio find-declaration failed:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-studio-find-usages (symbol &optional context-file args)
  "Find usages of SYMBOL via Android Studio.
CONTEXT-FILE defaults to variable `buffer-file-name'; ARGS supply flags."
  (interactive
   (let ((default (thing-at-point 'symbol t)))
     (list (read-string
            (if default
                (format "Find usages (default %s): " default)
              "Find usages for symbol: ")
            nil nil default)
           buffer-file-name
           (when (eq transient-current-command 'android-cli-studio)
             (transient-args 'android-cli-studio)))))
  (when (string-blank-p symbol)
    (user-error "Symbol cannot be empty"))
  (let* ((extra (append (and context-file
                             (list (format "--context-file=%s"
                                           (expand-file-name context-file))))
                        (list symbol)))
         (cmd (android-cli-studio--command "find-usages" args extra))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-studio-usages*" (cdr result))
      (error "Android Studio find-usages failed:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-studio-version-lookup (artifacts &optional args)
  "Look up latest versions of ARTIFACTS (list or space-separated string).
ARGS supply optional Transient flags."
  (interactive
   (list (read-string "Artifacts (space-separated, e.g. androidx.compose.ui:ui): ")
         (when (eq transient-current-command 'android-cli-studio)
           (transient-args 'android-cli-studio))))
  (let ((items (if (listp artifacts)
                   artifacts
                 (split-string artifacts "[[:space:]]+" t))))
    (unless items
      (user-error "At least one artifact is required"))
    (let* ((cmd (android-cli-studio--command
                 "version-lookup"
                 (android-cli-studio--filter-args args '("--pid=" "--project="))
                 items))
           (result (apply #'android-cli-run-command cmd)))
      (if (zerop (car result))
          (android-cli-display-output "*android-cli-studio-versions*" (cdr result))
        (error "Android Studio version-lookup failed:\n%s" (cdr result))))))

;;;###autoload (autoload 'android-cli-studio "android-cli-studio" nil t)
(transient-define-prefix android-cli-studio ()
  "Connect to a running Android Studio instance."
  ["Options"
   ("-p" "Project name or path" "--project=")
   ("-P" "Studio PID" "--pid=")
   ("-s" "Short output (declaration/usages)" "--short")]
  ["Actions"
   ("c" "Check running instances" android-cli-studio-check)
   ("o" "Open current file in Studio" android-cli-studio-open-file)
   ("a" "Analyze current file" android-cli-studio-analyze-file)
   ("d" "Find declaration" android-cli-studio-find-declaration)
   ("u" "Find usages" android-cli-studio-find-usages)
   ("v" "Version lookup (Maven/SDK)" android-cli-studio-version-lookup)])

(provide 'android-cli-studio)

;;; android-cli-studio.el ends here
