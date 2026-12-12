package com.example;

import org.springframework.web.bind.annotation.*;
import org.springframework.security.access.prepost.PreAuthorize;

@RestController
@RequestMapping("/api/users")
public class UserController {

    @GetMapping
    public String list() { return "ok"; }

    @GetMapping("/{id}")
    @PreAuthorize("hasRole('ADMIN')")
    public String get(@PathVariable Long id) { return "ok"; }

    @PostMapping(consumes = "application/json", produces = "application/json")
    public UserDto create(@RequestBody UserDto dto) { return dto; }
}
