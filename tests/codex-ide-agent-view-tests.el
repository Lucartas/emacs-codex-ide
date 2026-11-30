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

(provide 'codex-ide-agent-view-tests)
;;; codex-ide-agent-view-tests.el ends here
