;; What `golem:api/oplog-processor` leaves behind in a component with agents: the
;; function that returns its answer. Nothing calls it there. See build-component.sh.
(module (func (export "[task-return]process") (param i32 i32 i32) unreachable))
