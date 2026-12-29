;;; android-cli-create.el --- Scaffold Android projects with Android CLI -*- lexical-binding: t; -*-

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

;; Transient interface for creating new Android projects from official
;; templates via `android create'.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defun android-cli-create--parse-templates (output)
  "Extract template names from `android create --list' OUTPUT."
  (let (templates)
    (dolist (line (split-string (android-cli-clean-output output) "\n" t))
      (let ((trimmed (string-trim line)))
        (unless (or (string-empty-p trimmed)
                    (string-prefix-p "http" trimmed)
                    (string-prefix-p "..." trimmed)
                    (string-prefix-p "Unzipping" trimmed)
                    (string-prefix-p "Template name" trimmed)
                    (string-prefix-p "---" trimmed))
          (when (string-match "^\\([a-zA-Z0-9][a-zA-Z0-9._-]*\\)" trimmed)
            (push (match-string 1 trimmed) templates)))))
    (delete-dups (nreverse templates))))

(defun android-cli-create--templates ()
  "Return available project template names from `android create --list'."
  (let* ((result (android-cli-run "create" "--list"))
         (status (car result)))
    (when (zerop status)
      (android-cli-create--parse-templates (cdr result)))))

(defun android-cli-create--command (template &optional args)
  "Build an `android create' command for TEMPLATE and Transient ARGS."
  (apply #'android-cli-command
         (append '("create")
                 args
                 (and template
                      (not (string-empty-p template))
                      (list template)))))

(defun android-cli-create--output-dir (args)
  "Return the output directory specified in ARGS, or `default-directory'."
  (or (cl-some (lambda (arg)
                 (cond
                  ((string-prefix-p "--output=" arg)
                   (substring arg (length "--output=")))
                  ((string-prefix-p "-o=" arg)
                   (substring arg (length "-o=")))))
               args)
      default-directory))

;;;###autoload
(defun android-cli-create-list-templates ()
  "Display available Android project templates."
  (interactive)
  (let* ((result (android-cli-run "create" "--list"))
         (status (car result))
         (output (cdr result)))
    (if (zerop status)
        (android-cli-display-output "*android-cli-templates*" output)
      (error "Unable to list Android project templates:\n%s" output))))

;;;###autoload
(defun android-cli-create-project (template &optional args)
  "Create a new Android project from TEMPLATE with optional Transient ARGS."
  (interactive
   (let* ((templates (android-cli-create--templates))
          (default (or (car templates) "empty-activity"))
          (template (completing-read
                     (format "Project template (default %s): " default)
                     templates nil nil nil nil default))
          (targs (when (eq transient-current-command 'android-cli-create)
                   (transient-args 'android-cli-create))))
     (list template targs)))
  (let* ((cmd (android-cli-create--command template args))
         (out-dir (expand-file-name (android-cli-create--output-dir args))))
    (android-cli-start-comint
     cmd
     "*android-cli-create*"
     "android-cli-create"
     (format "Created Android project in %s" out-dir)
     "Failed to create Android project"
     (lambda ()
       (when (and (file-directory-p out-dir)
                  (yes-or-no-p (format "Open %s in Dired? " out-dir)))
         (dired out-dir))))))

;;;###autoload (autoload 'android-cli-create "android-cli-create" nil t)
(transient-define-prefix android-cli-create ()
  "Create a new Android project from official templates."
  ["Options"
   ("-n" "App name" "--name=")
   ("-a" "Application ID" "--application-id=")
   ("-s" "Namespace" "--namespace=")
   ("-m" "Min SDK" "--min-sdk=")
   ("-o" "Output directory" "--output=" :reader transient-read-directory)
   ("-f" "Overwrite non-empty directory" "--force")]
  ["Actions"
   ("l" "List templates" android-cli-create-list-templates)
   ("c" "Create project" android-cli-create-project)])

(provide 'android-cli-create)

;;; android-cli-create.el ends here
