#include <linux/sched.h>
#include <linux/cred.h>
#include <linux/fs.h>
#include <linux/pipe_fs_i.h>
#include <linux/rtmutex.h>
#include "kernel/locking/rtmutex_common.h"
#include <linux/mm_types.h>
#include <linux/sched/task.h>
#include <linux/sched/signal.h>
#include <linux/sched/task_stack.h>
#include <linux/seccomp.h>
#include <linux/cgroup.h>
#define O(st, f) ((unsigned long)__builtin_offsetof(struct st, f))
#define S(st) ((unsigned long)sizeof(struct st))
const unsigned long probe[] = {
 O(task_struct,tasks), O(task_struct,pid), O(task_struct,tgid), O(task_struct,real_parent),
 O(task_struct,parent), O(task_struct,thread_group), O(task_struct,mm), O(task_struct,active_mm),
 O(task_struct,real_cred), O(task_struct,cred), O(task_struct,comm), O(task_struct,files),
 O(task_struct,nsproxy), O(task_struct,signal), O(task_struct,thread), O(task_struct,stack),
 O(task_struct,atomic_flags), O(task_struct,prio), O(task_struct,static_prio), O(task_struct,normal_prio),
 O(task_struct,rt_priority), O(task_struct,seccomp), O(task_struct,pi_lock), O(task_struct,pi_waiters),
 O(task_struct,pi_top_task), O(task_struct,pi_blocked_on), O(task_struct,sched_task_group), O(task_struct,usage),
 S(task_struct),
 O(cred,usage), O(cred,uid), O(cred,gid), O(cred,suid), O(cred,sgid), O(cred,euid), O(cred,egid),
 O(cred,fsuid), O(cred,fsgid), O(cred,securebits), O(cred,cap_inheritable), O(cred,cap_permitted),
 O(cred,cap_effective), O(cred,cap_bset), O(cred,cap_ambient), O(cred,security), S(cred),
 O(rt_mutex_waiter,tree_entry), O(rt_mutex_waiter,pi_tree_entry), O(rt_mutex_waiter,task),
 O(rt_mutex_waiter,lock), O(rt_mutex_waiter,prio), O(rt_mutex_waiter,deadline), S(rt_mutex_waiter),
 O(rt_mutex,wait_lock), O(rt_mutex,waiters), O(rt_mutex,owner), S(rt_mutex),
 O(pipe_inode_info,nrbufs), O(pipe_inode_info,curbuf), O(pipe_inode_info,buffers),
 O(pipe_inode_info,readers), O(pipe_inode_info,writers), O(pipe_inode_info,files), O(pipe_inode_info,tmp_page),
 O(pipe_inode_info,bufs), O(pipe_inode_info,user), S(pipe_inode_info),
 O(pipe_buffer,page), O(pipe_buffer,offset), O(pipe_buffer,len), O(pipe_buffer,ops), O(pipe_buffer,flags), S(pipe_buffer),
 O(file,f_op), O(file,f_path), S(file), O(mm_struct,owner), S(mm_struct),
};
