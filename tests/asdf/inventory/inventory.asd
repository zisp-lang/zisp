(defsystem "inventory"
  :components ((:file "totals" :depends-on ("units" "prices"))
               (:file "units")
               (:file "prices")))
