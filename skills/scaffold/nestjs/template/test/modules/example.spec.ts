import { NotFoundException } from '@nestjs/common';
import { beforeEach, describe, expect, it } from 'vitest';
import { ExampleRepository } from '../../src/modules/example/example.repository';
import { ExampleService } from '../../src/modules/example/example.service';

describe('ExampleService', () => {
  let service: ExampleService;

  beforeEach(() => {
    service = new ExampleService(new ExampleRepository());
  });

  it('creates, reads, lists and removes an item', () => {
    const item = service.create({ name: 'one', description: 'first' });
    expect(service.findOne(item.id)).toEqual(item);
    expect(service.findAll()).toHaveLength(1);
    service.remove(item.id);
    expect(service.findAll()).toHaveLength(0);
  });

  it('updates only the fields that are given', () => {
    const item = service.create({ name: 'one', description: 'first' });
    expect(service.update(item.id, { name: 'two' })).toMatchObject({
      name: 'two',
      description: 'first',
    });
    expect(service.update(item.id, { description: 'second' })).toMatchObject({
      name: 'two',
      description: 'second',
    });
  });

  it('throws NotFoundException for an unknown id', () => {
    expect(() => service.findOne('missing')).toThrow(NotFoundException);
    expect(() => service.update('missing', { name: 'x' })).toThrow(NotFoundException);
    expect(() => service.remove('missing')).toThrow(NotFoundException);
  });
});
