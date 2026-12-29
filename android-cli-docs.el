;;; android-cli-docs.el --- Android Knowledge Base docs reader -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cat Emacs

;; Author: Cat Emacs
;; Keywords: tools docs android
;; Package-Requires: ((emacs "28.1") (transient "0.3.0"))
;; URL: https://github.com/cat-emacs/android-cli

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Search and read official Android Knowledge Base documentation via
;; `android docs search' and `android docs fetch'.  `kb://' links in both
;; search results and fetched articles are clickable.

;;; Code:

(require 'button)
(require 'subr-x)
(require 'thingatpt)
(require 'transient)
(require 'android-cli)

(defvar android-cli-docs-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "s") #'android-cli-docs-search)
    (define-key map (kbd "f") #'android-cli-docs-fetch)
    map)
  "Keymap for `android-cli-docs-mode'.")

(define-derived-mode android-cli-docs-mode special-mode "Android-Docs"
  "Major mode for viewing Android Knowledge Base search results and articles.")

(defun android-cli-docs--parse-search-results (output)
  "Parse numbered search entries from `android docs search' OUTPUT.
Each item is a plist with `:title', `:url', and `:summary'."
  (let (results current)
    (dolist (line (split-string (android-cli-clean-output output) "\n"))
      (cond
       ((string-match "^[[:space:]]*[0-9]+\\.[[:space:]]+\\(.+\\)$" line)
        (when current
          (push current results))
        (setq current (list :title (string-trim (match-string 1 line)))))
       ((and current
             (string-match "^[[:space:]]*URL:[[:space:]]*\\(kb://[^[:space:]]+\\)" line))
        (setq current (plist-put current :url (match-string 1 line))))
       ((and current
             (not (plist-get current :summary))
             (plist-get current :url)
             (not (string-blank-p line)))
        (setq current (plist-put current :summary (string-trim line))))))
    (when current
      (push current results))
    (nreverse results)))

(defun android-cli-docs--buttonize-kb-urls ()
  "Turn `kb://' URLs in the current buffer into clickable fetch buttons."
  (save-excursion
    (goto-char (point-min))
    (while (re-search-forward "\\(kb://[^[:space:])>\"]+\\)" nil t)
      (let ((start (match-beginning 1))
            (end (match-end 1))
            (url (match-string 1)))
        (make-text-button
         start end
         'action (lambda (_button) (android-cli-docs-fetch url))
         'follow-link t
         'help-echo (format "Fetch %s" url))))))

;;;###autoload
(defun android-cli-docs-search (query)
  "Search Android documentation for QUERY and display clickable results."
  (interactive
   (let ((default (thing-at-point 'symbol t)))
     (list (read-string
            (if default
                (format "Search Android docs (default %s): " default)
              "Search Android docs: ")
            nil nil default))))
  (when (string-blank-p query)
    (user-error "Search query cannot be empty"))
  (let* ((result (android-cli-run "docs" "search" query))
         (status (car result))
         (output (cdr result)))
    (unless (zerop status)
      (error "Android docs search failed:\n%s" output))
    (let ((entries (android-cli-docs--parse-search-results output))
          (buffer (get-buffer-create "*android-cli-docs-search*")))
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert (format "Android Docs Search: %s\n\n" query))
          (if entries
              (dolist (entry entries)
                (let ((title (plist-get entry :title))
                      (url (plist-get entry :url))
                      (summary (plist-get entry :summary)))
                  (if url
                      (insert-text-button
                       title
                       'action (lambda (_button) (android-cli-docs-fetch url))
                       'follow-link t
                       'help-echo (format "Fetch %s" url))
                    (insert title))
                  (insert "\n")
                  (when url
                    (insert "  " url "\n"))
                  (when summary
                    (insert "  " summary "\n"))
                  (insert "\n")))
            (insert output))
          (android-cli-docs--buttonize-kb-urls))
        (android-cli-docs-mode)
        (goto-char (point-min)))
      (pop-to-buffer buffer))))

;;;###autoload
(defun android-cli-docs-fetch (url)
  "Fetch and display Android documentation article at `kb://' URL."
  (interactive "sAndroid docs URL (kb://...): ")
  (when (string-blank-p url)
    (user-error "Documentation URL cannot be empty"))
  (let* ((result (android-cli-run "docs" "fetch" url))
         (status (car result))
         (output (cdr result)))
    (unless (zerop status)
      (error "Failed to fetch Android doc %s:\n%s" url output))
    (let ((buffer (get-buffer-create "*android-cli-docs*")))
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert output)
          (android-cli-docs--buttonize-kb-urls))
        (android-cli-docs-mode)
        (goto-char (point-min)))
      (pop-to-buffer buffer))))

;;;###autoload (autoload 'android-cli-docs "android-cli-docs" nil t)
(transient-define-prefix android-cli-docs ()
  "Search and read official Android Knowledge Base documentation."
  ["Documentation"
   ("s" "Search Android docs" android-cli-docs-search)
   ("f" "Fetch kb:// article" android-cli-docs-fetch)])

(provide 'android-cli-docs)

;;; android-cli-docs.el ends here
