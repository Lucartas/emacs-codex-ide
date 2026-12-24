;;; codex-ide-session-tests.el --- Tests for Codex session startup -*- lexical-binding: t; -*-

(require 'ert)
(require 'codex-ide-test-fixtures)
(require 'codex-ide)

(ert-deftest codex-ide-compact-waits-for-the-turn-and-preserves-the-draft ()
  (codex-ide-test-with-fake-processes
    (with-temp-buffer
      (codex-ide-session-mode)
      (let ((session (make-codex-ide-session
                      :buffer (current-buffer)
                      :directory default-directory
                      :process (make-pipe-process :name "compaction-test")
                      :pending-requests (make-hash-table)
                      :thread-id "thread-1"
                      :status "idle"))
            (draft "Unsent draft")
            requests)
        (setq-local codex-ide--session session)
        (codex-ide--insert-input-prompt session draft)
        (cl-letf (((symbol-function 'codex-ide--request-sync)
                   (lambda (&rest args)
                     (push args requests)
                     nil)))
          (codex-ide-compact)
          (should (equal requests
                         (list (list session "thread/compact/start"
                                     '((threadId . "thread-1"))))))
          (should-not (codex-ide-session-current-turn-id session))
          (should-error (codex-ide-compact) :type 'user-error)
          (should-error (codex-ide-submit) :type 'user-error)
          (should (equal (codex-ide--current-input session) draft))
          (codex-ide--handle-notification
           session '((method . "turn/started")
                     (params . ((threadId . "thread-1")
                                (model . "test-model")
                                (turn . ((id . "compaction-turn")))))))
          (should-not (codex-ide--compaction-start-pending-p session))
          (should-error (codex-ide-compact) :type 'user-error)
          (codex-ide-interrupt)
          (should (equal (nth 1 (car requests)) "turn/interrupt"))
          (codex-ide--handle-notification
           session '((method . "turn/completed")
                     (params . ((threadId . "thread-1")
                                (turn . ((id . "compaction-turn")
                                         (status . "interrupted")))))))
          (should (equal (codex-ide--current-input session) draft))
          (should-not (codex-ide-session-current-turn-id session))
          (should-not (string-search "Compacted conversation context" (buffer-string))))))))

(ert-deftest codex-ide-compact-allows-retry-after-request-failure ()
  (codex-ide-test-with-fake-processes
    (with-temp-buffer
      (let ((session (make-codex-ide-session
                      :buffer (current-buffer)
                      :process (make-pipe-process :name "compaction-test")))
            (reject-request t))
        (setq-local codex-ide--session session)
        (cl-letf (((symbol-function 'codex-ide--request-sync)
                   (lambda (&rest _)
                     (when reject-request
                       (error "Compaction request failed")))))
          (should-error (codex-ide-compact) :type 'user-error)
          (setf (codex-ide-session-thread-id session) "thread-1")
          (should-error (codex-ide-compact) :type 'error)
          (should-not (codex-ide--compaction-start-pending-p session))
          (setq reject-request nil)
          (codex-ide-compact)
          (should (codex-ide--compaction-start-pending-p session)))))))

(ert-deftest codex-ide-startup-rejects-older-cli-before-launch ()
  (codex-ide-test-with-fixture (codex-ide-test--make-temp-project)
    (dolist (output '("codex-cli 0.170.9" "codex-cli 0.171.0-alpha.1"))
      (cl-letf (((symbol-function 'codex-ide--cli-version-output) (lambda () output))
                ((symbol-function 'make-pipe-process)
                 (lambda (&rest _) (ert-fail "Started app-server with an old CLI"))))
        (let ((err (should-error (codex-ide--create-query-session)
                                 :type 'user-error)))
          (should (string-search "requires Codex CLI 0.171.0" (error-message-string err)))
          (should (string-search (substring output (length "codex-cli "))
                                 (error-message-string err))))))))

(ert-deftest codex-ide-startup-accepts-supported-cli-and-warns-on-unknown-version ()
  (codex-ide-test-with-fixture (codex-ide-test--make-temp-project)
    (codex-ide-test-with-fake-processes
      (dolist (output '("codex-cli 0.171.0+build.1" "codex-cli local-build"))
        (let (warnings)
          (cl-letf (((symbol-function 'codex-ide--cli-version-output) (lambda () output))
                    ((symbol-function 'display-warning)
                     (lambda (_type message &rest _) (push message warnings))))
            (should (codex-ide--live-session-p (codex-ide--create-query-session)))
            (if (string-suffix-p "local-build" output)
                (should (string-search "Could not verify Codex CLI version" (car warnings)))
              (should-not warnings))))))))

(ert-deftest codex-ide-initialize-records-app-server-codex-home ()
  (codex-ide-test-with-fixture (codex-ide-test--make-temp-project)
    (codex-ide-test-with-fake-processes
      (let ((session (codex-ide--create-query-session)))
        (cl-letf (((symbol-function 'codex-ide--request-sync)
                   (lambda (_session method _params)
                     (should (equal method "initialize"))
                     '((codexHome . "/tmp/codex-home/")))))
          (codex-ide--initialize-session session)
          (should (equal (codex-ide--session-metadata-get session :codex-home)
                         "/tmp/codex-home")))))))

(provide 'codex-ide-session-tests)

;;; codex-ide-session-tests.el ends here
