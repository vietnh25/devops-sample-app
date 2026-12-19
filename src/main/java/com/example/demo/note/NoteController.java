package com.example.demo.note;

import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/notes")
public class NoteController {
    private final NoteRepository repository;

    public NoteController(NoteRepository repository) {
        this.repository = repository;
    }

    public record NoteRequest(String content) {
    }

    @GetMapping
    public List<Note> list() {
        return repository.findTop50ByOrderByCreatedAtDesc();
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public Note create(@RequestBody NoteRequest request) {
        String content = request.content() == null ? "" : request.content().strip();
        if (content.isEmpty() || content.length() > 500) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "content phải từ 1 đến 500 ký tự");
        }
        return repository.save(new Note(content));
    }
}
