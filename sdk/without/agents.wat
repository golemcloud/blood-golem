;; What `golem:agent/guest` leaves behind in a log processor: the functions that return
;; its answers. Nothing calls them there. See build-component.sh.
(module
  (func (export "[task-return]initialize") (param i32 i32 i32 i32 i32 i32 i32 i32 i32 i32) unreachable)
  (func (export "[task-return]invoke") (param i32 i32 i32 i32 i32 i32 i32 i32 i32 i32) unreachable))
