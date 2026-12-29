;;; android-cli-sdk.el --- Android SDK package manager -*- lexical-binding: t; -*-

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

;; Transient interface for managing Android SDK packages via `android sdk'
;; (`list', `install', `update', and `remove').

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'android-cli)

(defun android-cli-sdk--parse-inventory (output)
  "Return plist of `:installed' and `:available' SDK packages from OUTPUT."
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
             (not (string-match-p "^[[:space:]]*(" line))
             (not (string-match-p "^[[:space:]]*path[[:space:]]" line))
             (not (string-match-p "^[[:space:]]*---" line))
             (string-match "^[[:space:]]*\\([^|[:space:]]+\\)" line))
        (let ((pkg (match-string 1 line)))
          (if (eq section 'installed)
              (push pkg installed)
            (push pkg available))))))
    (setq installed (delete-dups (nreverse installed))
          available (delete-dups (nreverse available)))
    (list :installed installed
          :available (seq-difference available installed #'string=))))

(defun android-cli-sdk--global-flags (args)
  "Extract `android sdk' global options from Transient ARGS."
  (seq-filter
   (lambda (arg)
     (or (string= arg "--ignore-outdated-xmls")
         (string-prefix-p "--platform=" arg)))
   args))

(defun android-cli-sdk--channel-flags (args)
  "Extract channel and downgrade flags from Transient ARGS."
  (seq-filter
   (lambda (arg)
     (member arg '("--beta" "--canary" "--force" "--no-downgrade")))
   args))

(defun android-cli-sdk--list-flags (args)
  "Extract `android sdk list' options from Transient ARGS."
  (seq-filter
   (lambda (arg)
     (member arg '("--all" "--all-versions" "--beta" "--canary")))
   args))

(defun android-cli-sdk--command (subcommand args &optional extra)
  "Build an `android sdk SUBCOMMAND' command from Transient ARGS and EXTRA."
  (apply #'android-cli-command
         (append '("sdk")
                 (android-cli-sdk--global-flags args)
                 (list subcommand)
                 extra)))

(defun android-cli-sdk--inventory (&optional args)
  "Query installed and available SDK packages using optional ARGS."
  (let* ((cmd (android-cli-sdk--command
               "list" args
               (delete-dups (append '("--all") (android-cli-sdk--list-flags args)))))
         (result (apply #'android-cli-run-command cmd)))
    (unless (zerop (car result))
      (error "Unable to list Android SDK packages:\n%s" (cdr result)))
    (android-cli-sdk--parse-inventory (cdr result))))

;;;###autoload
(defun android-cli-sdk-list (&optional pattern args)
  "List Android SDK packages matching optional PATTERN with ARGS."
  (interactive
   (list (read-string "Filter pattern (optional, supports *): ")
         (when (eq transient-current-command 'android-cli-sdk)
           (transient-args 'android-cli-sdk))))
  (let* ((extra (append (android-cli-sdk--list-flags args)
                        (and pattern (not (string-empty-p pattern))
                             (list pattern))))
         (cmd (android-cli-sdk--command "list" args extra))
         (result (apply #'android-cli-run-command cmd)))
    (if (zerop (car result))
        (android-cli-display-output "*android-cli-sdk*" (cdr result))
      (error "Unable to list Android SDK packages:\n%s" (cdr result)))))

;;;###autoload
(defun android-cli-sdk-install (package &optional args)
  "Install Android SDK PACKAGE asynchronously with optional ARGS."
  (interactive
   (let* ((targs (when (eq transient-current-command 'android-cli-sdk)
                   (transient-args 'android-cli-sdk)))
          (inv (ignore-errors (android-cli-sdk--inventory targs)))
          (candidates (append (plist-get inv :available)
                              (plist-get inv :installed))))
     (list (completing-read "Install SDK package: " candidates nil nil)
           targs)))
  (when (string-empty-p package)
    (user-error "SDK package cannot be empty"))
  (let ((cmd (android-cli-sdk--command
              "install" args
              (append (android-cli-sdk--channel-flags args) (list package)))))
    (android-cli-start-comint
     cmd
     "*android-cli-sdk-install*"
     "android-cli-sdk-install"
     (format "Installed SDK package %s" package)
     (format "Failed to install SDK package %s" package))))

;;;###autoload
(defun android-cli-sdk-update (&optional package args)
  "Update Android SDK PACKAGE, or all packages when PACKAGE is empty.
ARGS are optional Transient flags."
  (interactive
   (let* ((targs (when (eq transient-current-command 'android-cli-sdk)
                   (transient-args 'android-cli-sdk)))
          (inv (ignore-errors (android-cli-sdk--inventory targs)))
          (installed (plist-get inv :installed)))
     (list (completing-read "Update SDK package (blank for all): "
                            installed nil nil)
           targs)))
  (let* ((target (and package (not (string-empty-p package)) package))
         (cmd (android-cli-sdk--command
               "update" args
               (append (android-cli-sdk--channel-flags args)
                       (and target (list target))))))
    (android-cli-start-comint
     cmd
     "*android-cli-sdk-update*"
     "android-cli-sdk-update"
     (if target
         (format "Updated SDK package %s" target)
       "Updated Android SDK packages")
     (if target
         (format "Failed to update SDK package %s" target)
       "Failed to update Android SDK packages"))))

;;;###autoload
(defun android-cli-sdk-remove (package &optional args)
  "Remove installed Android SDK PACKAGE with optional ARGS."
  (interactive
   (let* ((targs (when (eq transient-current-command 'android-cli-sdk)
                   (transient-args 'android-cli-sdk)))
          (inv (android-cli-sdk--inventory targs))
          (installed (plist-get inv :installed)))
     (unless installed
       (user-error "No installed Android SDK packages found"))
     (list (completing-read "Remove SDK package: " installed nil t)
           targs)))
  (when (yes-or-no-p (format "Remove Android SDK package %s? " package))
    (let ((cmd (android-cli-sdk--command "remove" args (list package))))
      (android-cli-start-comint
       cmd
       "*android-cli-sdk-remove*"
       "android-cli-sdk-remove"
       (format "Removed SDK package %s" package)
       (format "Failed to remove SDK package %s" package)))))

;;;###autoload (autoload 'android-cli-sdk "android-cli-sdk" nil t)
(transient-define-prefix android-cli-sdk ()
  "Manage Android SDK packages via `android sdk'."
  ["Options"
   ("-a" "Include available packages" "--all")
   ("-v" "Include all versions" "--all-versions")
   ("-b" "Include beta channel" "--beta")
   ("-c" "Include canary channel" "--canary")
   ("-f" "Force downgrade" "--force")
   ("-n" "Skip downgrades" "--no-downgrade")
   ("-p" "Target platform" "--platform=")]
  ["Actions"
   ("l" "List packages" android-cli-sdk-list)
   ("i" "Install package" android-cli-sdk-install)
   ("u" "Update package(s)" android-cli-sdk-update)
   ("r" "Remove package" android-cli-sdk-remove)])

(provide 'android-cli-sdk)

;;; android-cli-sdk.el ends here
