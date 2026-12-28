;;;; Ebug runtime for SBCL: line stops, frames and locals over stdin/stdout.
(sb-ext:restrict-compiler-policy 'debug 3)

(defpackage :ebug-rt
  (:use :cl)
  (:export #:at #:run))
(in-package :ebug-rt)

(defvar *out* *standard-output*)
(defvar *in* *standard-input*)
(defvar *file* nil)
(defvar *original* nil)
(defvar *lines* (make-hash-table))
(defvar *breaks* (make-hash-table))
(defvar *mode* :run)
(defvar *target* 0)
(defvar *refs* (make-hash-table))
(defvar *active* nil)

(defun json-string (s stream)
  (write-char #\" stream)
  (loop for c across s do
    (case c
      (#\" (write-string "\\\"" stream))
      (#\\ (write-string "\\\\" stream))
      (#\Newline (write-string "\\n" stream))
      (#\Return (write-string "\\r" stream))
      (#\Tab (write-string "\\t" stream))
      (t (if (< (char-code c) 32)
             (format stream "\\u~4,'0x" (char-code c))
             (write-char c stream)))))
  (write-char #\" stream))

(defun json (x stream)
  "Objects are (:obj key value ...), arrays are lists starting with :arr."
  (cond ((stringp x) (json-string x stream))
        ((integerp x) (format stream "~d" x))
        ((eq x t) (write-string "true" stream))
        ((null x) (write-string "null" stream))
        ((eq (car x) :obj)
         (write-char #\{ stream)
         (loop for (k v . more) on (cdr x) by #'cddr do
           (json-string k stream) (write-char #\: stream) (json v stream)
           (when more (write-char #\, stream)))
         (write-char #\} stream))
        ((eq (car x) :arr)
         (write-char #\[ stream)
         (loop for (v . more) on (cdr x) do
           (json v stream)
           (when more (write-char #\, stream)))
         (write-char #\] stream))))

(defun emit (object)
  (finish-output *standard-output*)
  (write-char (code-char 30) *out*)
  (write-string "EBUG " *out*)
  (json object *out*)
  (terpri *out*)
  (finish-output *out*))

(defun show (value)
  (let ((s (handler-case
               (let ((*print-length* 20) (*print-level* 4) (*print-pretty* nil) (*print-circle* t))
                 (prin1-to-string value))
             (error () "#<unprintable>"))))
    (if (> (length s) 160) (concatenate 'string (subseq s 0 157) "...") s)))

(defun expandable-p (value)
  (or (consp value) (hash-table-p value) (typep value 'structure-object)
      (and (vectorp value) (not (stringp value)) (plusp (length value)))))

(defun describe-value (name value)
  (let ((ref 0))
    (when (expandable-p value)
      (setf ref (1+ (hash-table-count *refs*)))
      (setf (gethash ref *refs*) value))
    (list :obj "name" name "value" (show value)
          "type" (string-downcase (princ-to-string (type-of value))) "ref" ref)))

(defun children (value)
  (cond ((hash-table-p value)
         (loop for k being the hash-keys of value using (hash-value v)
               repeat 200 collect (describe-value (show k) v)))
        ((consp value)
         (loop for tail = value then (cdr tail) for i from 0 below 200 while (consp tail)
               collect (describe-value (format nil "~d" i) (car tail))))
        ((vectorp value)
         (loop for i from 0 below (min 200 (length value))
               collect (describe-value (format nil "~d" i) (aref value i))))
        (t (loop for slot in (sb-mop:class-slots (class-of value))
                 for name = (sb-mop:slot-definition-name slot)
                 collect (describe-value (string-downcase (symbol-name name)) (slot-value value name))))))

(defun frame-file (frame)
  (ignore-errors
    (sb-c::debug-source-namestring
     (sb-di:code-location-debug-source (sb-di:frame-code-location frame)))))

(defun user-frames ()
  (loop for frame = (sb-di:top-frame) then (sb-di:frame-down frame)
        while frame
        when (equal (frame-file frame) *file*) collect frame))

(defun frame-variables (frame)
  "List of (symbol . value) for the variables that are live in FRAME."
  (let ((vars '()))
    (ignore-errors
      (let ((location (sb-di:frame-code-location frame)))
        (sb-di:do-debug-fun-vars (v (sb-di:frame-debug-fun frame))
          (when (eq (sb-di:debug-var-validity v location) :valid)
            (let ((symbol (sb-di:debug-var-symbol v)))
              (when (and (symbol-package symbol)
                         (not (assoc symbol vars))
                         (not (eql 0 (search "SB-" (package-name (symbol-package symbol))))))
                (push (cons symbol (sb-di:debug-var-value v frame)) vars)))))))
    (nreverse vars)))

(defun frame-name (frame)
  (let ((name (sb-di:debug-fun-name (sb-di:frame-debug-fun frame))))
    (cond ((symbolp name) (string-downcase (symbol-name name)))
          ((and (consp name) (member (car name) '(flet labels)))
           (string-downcase (princ-to-string (second name))))
          ((and (consp name) (eq (car name) 'lambda)) "lambda")
          (t "toplevel"))))

(defun evaluate (text frame)
  (let ((vars (and frame (frame-variables frame))))
    (handler-case
        (let ((form (let ((*package* (find-package :cl-user))) (read-from-string text))))
          (values (eval `(let ,(loop for (s . v) in vars collect `(,s ',v))
                           (declare (ignorable ,@(mapcar #'car vars)))
                           ,form))
                  nil))
      (error (e) (values nil (princ-to-string e))))))

(defun set-breaks (lines)
  (clrhash *breaks*)
  (dolist (l lines) (setf (gethash l *breaks*) t)))

(defun serve (reason text line frames)
  (clrhash *refs*)
  (emit (list :obj "type" "stopped" "reason" reason "text" text
              "frames" (cons :arr
                             (loop for frame in frames for i from 0
                                   collect (list :obj "name" (frame-name frame) "path" *original*
                                                 "line" (if (zerop i) line 0)
                                                 "locals" (cons :arr (loop for (s . v) in (frame-variables frame)
                                                                           collect (describe-value (string-downcase (symbol-name s)) v))))))))
  (loop
    (let ((command (let ((*read-eval* nil) (*package* (find-package :ebug-rt)))
                     (let ((input (read-line *in* nil nil)))
                       (if input (read-from-string input) '(:quit))))))
      (case (first command)
        (:continue (setf *mode* :run) (return))
        (:next (setf *mode* :next *target* (length (user-frames))) (return))
        (:step-out (setf *mode* :out *target* (length (user-frames))) (return))
        (:step-in (setf *mode* :in) (return))
        (:breakpoints (set-breaks (rest command)))
        (:eval (multiple-value-bind (value err) (evaluate (third command) (nth (1- (fourth command)) frames))
                 (emit (list :obj "type" "result" "id" (second command)
                             "value" (and (not err) (show value)) "error" err))))
        (:children (emit (list :obj "type" "children" "id" (second command)
                               "list" (cons :arr (children (gethash (third command) *refs*))))))
        (:quit (sb-ext:exit :code 0 :abort t))))))

(defvar *last-line* 0)

(defun check (id)
  (unless *active*
    (let ((line (gethash id *lines*)))
      (setf *last-line* line)
      (when (or (gethash line *breaks*) (not (eq *mode* :run)))
        (let ((frames (user-frames)))
          (when (or (gethash line *breaks*)
                    (eq *mode* :in)
                    (and (eq *mode* :next) (<= (length frames) *target*))
                    (and (eq *mode* :out) (< (length frames) *target*)))
            (let ((*active* t))
              (serve (if (gethash line *breaks*) "breakpoint" "step") nil line frames))))))))

(defmacro at (id form)
  `(progn (check ,id) ,form))

(defun run (&key file original points breaks stop-on-entry)
  (setf *file* file *original* original)
  (loop for (id . line) in points do (setf (gethash id *lines*) line))
  (set-breaks breaks)
  (when stop-on-entry (setf *mode* :in))
  (let ((code 0))
    (block program
      (handler-bind ((error (lambda (e)
                              (format t "~&error: ~a~%" e)
                              (let ((*active* t))
                                (serve "exception" (princ-to-string e) *last-line* (user-frames)))
                              (setf code 1)
                              (return-from program))))
        (let ((*package* (find-package :cl-user))
              ;; the program must not read the debugger's command stream
              (*standard-input* (make-concatenated-stream)))
          (load file))))
    (finish-output)
    (sb-ext:exit :code code :abort t)))
