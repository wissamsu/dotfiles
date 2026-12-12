package com.example

import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

@RestController
@RequestMapping("/api/items")
class KtController {
    @GetMapping
    fun list(): String = "ok"

    @PostMapping
    fun create(@RequestBody dto: UserDto): UserDto = dto
}
