;;; codex-ide-protocol-tests.el --- Tests for protocol helpers -*- lexical-binding: t; -*-

;;; Commentary:

;; Focused ERT coverage for JSON-RPC request/response helpers.

;;; Code:

(require 'ert)
(require 'codex-ide-test-fixtures)
(require 'codex-ide)

(ert-deftest codex-ide-request-sync-preserves-jsonrpc-error-code ()
  (let ((project-dir (codex-ide-test--make-temp-project)))
    (codex-ide-test-with-fixture project-dir
      (codex-ide-test-with-fake-processes
        (let* ((session (codex-ide--create-process-session))
               (pending (codex-ide-session-pending-requests session)))
          (cl-letf (((symbol-function 'codex-ide--jsonrpc-send)
                     (lambda (_session payload)
                       (funcall
                        (gethash (alist-get 'id payload) pending)
                        nil
                        '((code . -32601)
                          (message . "Invalid request"))))))
            (let ((err (should-error
                        (codex-ide--request-sync session "thread/delete" nil)
                        :type 'error)))
              (should (string-match-p
                       (regexp-quote "-32601")
                       (error-message-string err))))))))))

(ert-deftest codex-ide-list-threads-uses-included-thread-ids-without-cwd ()
  (let ((project-dir (codex-ide-test--make-temp-project))
        (captured-params nil))
    (codex-ide-test-with-fixture project-dir
      (codex-ide-test-with-fake-processes
        (let ((session (codex-ide--create-process-session))
              (thread-ids '("thread-alpha" "thread-beta")))
          (cl-letf (((symbol-function 'codex-ide--request-sync)
                     (lambda (_session method params)
                       (should (equal method "thread/list"))
                       (setq captured-params params)
                       '((data . [((id . "thread-alpha"))
                                  ((id . "thread-beta"))])))))
            (should (equal (codex-ide--list-threads
                            session
                            :included-thread-ids thread-ids)
                           '(((id . "thread-alpha"))
                             ((id . "thread-beta")))))
            (should (equal captured-params
                           `((limit . 2)
                             (sortKey . "updated_at")
                             (includedThreadIds . ,(vconcat thread-ids))
                             (modelProviders . []))))))))))

(provide 'codex-ide-protocol-tests)

;;; codex-ide-protocol-tests.el ends here
