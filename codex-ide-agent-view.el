;;; codex-ide-agent-view.el --- Inspect a worker on its owning app-server -*- lexical-binding: t; -*-

;;; Commentary:

;; A worker view shares the parent's transport.  It has no composer or
;; process of its own.  History and notifications use the same item IDs.

;;; Code:

(require 'ewoc)
(require 'json)
(require 'codex-ide-protocol)

(defvar-local codex-ide-agent-view--owner nil)
(defvar-local codex-ide-agent-view--id nil)
(defvar-local codex-ide-agent-view--items nil)
(defvar-local codex-ide-agent-view--nodes nil)
(defvar-local codex-ide-agent-view--live nil)

(define-derived-mode codex-ide-agent-view-mode special-mode "Codex Worker"
  "Inspect a Codex worker's transcript.")

(define-key codex-ide-agent-view-mode-map (kbd "a") #'codex-ide-agent-picker)

(defun codex-ide-agent-view--print (item)
  "Insert transcript ITEM at point."
  (let* ((type (alist-get 'type item))
         (kind (codex-ide--thread-read--item-kind item))
         (title (pcase kind ('user "User") ('assistant "Assistant") (_ type)))
         (body (cond
                ((memq kind '(user assistant))
                 (codex-ide--thread-read--message-text item))
                ((equal type "commandExecution")
                 (string-join (delq nil (list (alist-get 'command item)
                                              (alist-get 'aggregatedOutput item)
                                              (when-let* ((code (alist-get 'exitCode item)))
                                                (format "Exit code %s" code))))
                              "\n"))
                (t (let ((json-encoding-pretty-print t)) (json-encode item))))))
    (insert (propertize (or title "Item") 'face 'bold) "\n" (or body "") "\n")))

(defun codex-ide-agent-view--put (item)
  "Insert or update ITEM, preserving its position on completion."
  (let* ((id (alist-get 'id item))
         (node (gethash id codex-ide-agent-view--nodes))
         (inhibit-read-only t))
    (if node
        (progn (ewoc-set-data node item)
               (ewoc-invalidate codex-ide-agent-view--items node))
      (let ((new (ewoc-enter-last codex-ide-agent-view--items item)))
        (when id (puthash id new codex-ide-agent-view--nodes))))))

(defun codex-ide-agent-view--forget ()
  "Remove this view from its owner's notification routing table."
  (let ((views (codex-ide--session-metadata-get codex-ide-agent-view--owner :worker-views)))
    (when views (remhash codex-ide-agent-view--id views))))

(defun codex-ide-agent-view--notify (owner message)
  "Deliver an incoming worker notification MESSAGE from OWNER."
  (let* ((params (alist-get 'params message))
         (views (codex-ide--session-metadata-get owner :worker-views))
         (buffer (and views (gethash (alist-get 'threadId params) views))))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (when codex-ide-agent-view--live
          (pcase (alist-get 'method message)
            ((or "item/started" "item/completed")
             (when-let* ((item (alist-get 'item params)))
               (codex-ide-agent-view--put item)))
            ((and method (or "item/agentMessage/delta" "item/commandExecution/outputDelta"))
             (let* ((id (alist-get 'itemId params))
                    (node (gethash id codex-ide-agent-view--nodes))
                    (agent (equal method "item/agentMessage/delta"))
                    (item (if node (copy-alist (ewoc-data node))
                            (list (cons 'id id)
                                  (cons 'type (if agent "agentMessage" "commandExecution")))))
                    (field (if agent 'text 'aggregatedOutput)))
               (setf (alist-get field item)
                     (concat (alist-get field item) (alist-get 'delta params)))
               (codex-ide-agent-view--put item)))))))))

(defun codex-ide-agent-view--attach (owner id)
  "Attach to worker ID on OWNER, or return nil if only inspection is available."
  (condition-case err
      (progn
        (codex-ide--request-sync owner "thread/resume" (list (cons 'threadId id)))
        t)
    (error
     (unless (string-search "cannot resume an unloaded multi-agent v2 sub-agent"
                            (error-message-string err))
       (signal (car err) (cdr err)))
     nil)))

(defun codex-ide-agent-view-open (owner thread)
  "Inspect THREAD using OWNER's app-server connection."
  (let* ((id (alist-get 'id thread))
         (views (or (codex-ide--session-metadata-get owner :worker-views)
                    (let ((table (make-hash-table :test #'equal)))
                      (codex-ide--session-metadata-put owner :worker-views table)
                      table)))
         (buffer (gethash id views))
         attached)
    (unless (buffer-live-p buffer)
      (setq attached (codex-ide-agent-view--attach owner id))
      (setq buffer (generate-new-buffer
                    (format "*Codex worker: %s*" (or (alist-get 'agentNickname thread) id))))
      (with-current-buffer buffer
        (codex-ide-agent-view-mode)
        (setq-local default-directory (or (alist-get 'cwd thread)
                                          (codex-ide-session-directory owner)))
        (setq header-line-format (if attached "Live worker transcript" "Recorded worker transcript")
              codex-ide-agent-view--owner owner
              codex-ide-agent-view--id id
              codex-ide-agent-view--nodes (make-hash-table :test #'equal))
        (let ((inhibit-read-only t))
          (setq codex-ide-agent-view--items (ewoc-create #'codex-ide-agent-view--print)))
        (puthash id buffer views)
        (add-hook 'kill-buffer-hook #'codex-ide-agent-view--forget nil t)
        ;; Install the snapshot in the response callback so later notifications
        ;; in the same process-filter chunk are applied after it.
        (condition-case err
            (codex-ide--request-async
             owner "thread/read" (codex-ide--thread-read-params id t)
             (lambda (result failure)
               (when (buffer-live-p buffer)
                 (with-current-buffer buffer
                   (if failure
                       (progn (kill-buffer buffer)
                              (message "Could not read worker: %s"
                                       (codex-ide--format-jsonrpc-error failure)))
                     (seq-doseq (turn (codex-ide--thread-read-turns result))
                       (seq-doseq (item (codex-ide--thread-read-items turn))
                         (codex-ide-agent-view--put item)))
                     (setq codex-ide-agent-view--live attached)
                     (goto-char (point-max)))))))
          (error (kill-buffer buffer) (signal (car err) (cdr err))))))
    (when (buffer-live-p buffer) (pop-to-buffer buffer))))

(provide 'codex-ide-agent-view)
;;; codex-ide-agent-view.el ends here
