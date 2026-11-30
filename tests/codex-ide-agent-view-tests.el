;;; codex-ide-agent-view-tests.el --- Worker inspection tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'codex-ide)

(ert-deftest codex-ide-agent-view-follows-worker-on-owner-connection ()
  (let* ((owner (make-codex-ide-session :thread-id "main" :directory "/tmp/"))
         (thread '((id . "worker") (parentThreadId . "main") (agentNickname . "Worker")))
         buffer methods)
    (unwind-protect
        (cl-letf (((symbol-function 'codex-ide--get-default-session-for-current-buffer)
                   (lambda () owner))
                  ((symbol-function 'codex-ide--pick-agent-thread)
                   (lambda (_owner _id) thread))
                  ((symbol-function 'pop-to-buffer) (lambda (view &rest _) (setq buffer view)))
                  ((symbol-function 'codex-ide--request-sync)
                   (lambda (session method params)
                     (should (eq session owner))
                     (should (equal params '((threadId . "worker"))))
                     (push method methods)))
                  ((symbol-function 'codex-ide--request-async)
                   (lambda (session method params callback)
                     (should (eq session owner))
                     (should (equal params '((threadId . "worker") (includeTurns . t))))
                     (push method methods)
                     (funcall callback
                              '((thread (turns . [((items . [((id . "i") (type . "agentMessage")
                                                              (text . "Reading"))]))]))) nil))))
          (codex-ide-agent-picker)
          (codex-ide-agent-view-open owner thread)
          (should (equal (reverse methods) '("thread/resume" "thread/read")))
          (codex-ide--process-message
           owner "{\"method\":\"item/agentMessage/delta\",\"params\":{\"threadId\":\"worker\",\"itemId\":\"i\",\"delta\":\" files\"}}")
          (with-current-buffer buffer
            (should buffer-read-only)
            (should (string-search "Reading files" (buffer-string))))
          (should (equal (codex-ide-session-thread-id owner) "main")))
      (when (buffer-live-p buffer) (kill-buffer buffer)))))

(ert-deftest codex-ide-agent-view-inspects-unloaded-worker ()
  (let ((owner (make-codex-ide-session :directory "/tmp/"))
        (thread '((id . "unloaded") (parentThreadId . "main")))
        buffer)
    (unwind-protect
        (cl-letf (((symbol-function 'codex-ide--request-sync)
                   (lambda (&rest _)
                     (error "cannot resume an unloaded multi-agent v2 sub-agent through its parent")))
                  ((symbol-function 'codex-ide--request-async)
                   (lambda (session method params callback)
                     (should (eq session owner))
                     (should (equal method "thread/read"))
                     (should (equal params '((threadId . "unloaded") (includeTurns . t))))
                     (funcall callback
                              '((thread (turns . [((items . [((type . "commandExecution")
                                                              (command . "pwd")
                                                              (aggregatedOutput . "/tmp"))]))])))
                              nil)))
                  ((symbol-function 'pop-to-buffer) (lambda (view &rest _) (setq buffer view))))
          (codex-ide-agent-view-open owner thread)
          (with-current-buffer buffer
            (should buffer-read-only)
            (should-not codex-ide-agent-view--live)
            (should (string-search "Recorded" header-line-format))
            (should (string-search "pwd\n/tmp" (buffer-string)))))
      (when (buffer-live-p buffer) (kill-buffer buffer)))))

(ert-deftest codex-ide-agent-view-propagates-unrelated-attach-errors ()
  (cl-letf (((symbol-function 'codex-ide--request-sync)
             (lambda (&rest _) (user-error "Permission denied")))
            ((symbol-function 'codex-ide--request-async)
             (lambda (&rest _) (ert-fail "Unexpected history request"))))
    (should-error (codex-ide-agent-view-open
                   (make-codex-ide-session) '((id . "worker")))
                  :type 'user-error)))

(provide 'codex-ide-agent-view-tests)
;;; codex-ide-agent-view-tests.el ends here
